// Learn together: the signalling rooms and TURN credentials.
//
// Two readers pair their apps over a WebRTC data channel; this is only the
// introduction. The host opens a room and gets a short code, the guest types
// the code, and the two SDP descriptions (with every ICE candidate already
// gathered: no trickle) cross through the room. After that the apps talk
// directly, or through Cloudflare's TURN relay, and never come back here.
// Nothing about the reading passes through: only SDP and ICE.
//
// A pairing is four requests when the guest is quick:
//
//   host   POST /together/rooms              -> code, token, ICE servers
//   host   POST /together/rooms/CODE/host    (offer)  ... held for the answer
//   guest  POST /together/rooms/CODE/join    -> offer, guest token, ICE servers
//   guest  POST /together/rooms/CODE/answer  (answer) -> the host's held call returns
//
// plus one more host call for every HOLD_MS the guest takes to type the code.
//
// The pure parts — the room's rules and the router — live here, free of
// Workers-only globals, so they are tested with plain Node (../../test); the
// Durable Object and the entry point that wire them to Cloudflare are in
// worker.ts.

import { originAllowed } from "../../src/proxy.ts";

/** How long a room lives from creation: long enough to read a code aloud. */
export const ROOM_TTL_MS = 10 * 60 * 1000;

/**
 * How long a waiting call is held open before it answers "not yet". Under
 * Cloudflare's 100 s idle limit with room to spare, and long enough that a
 * guest typing the code usually costs the host no second call.
 */
export const HOLD_MS = 50 * 1000;

/**
 * The largest SDP accepted. A data-channel-only offer with a full set of
 * gathered candidates (host, reflexive and relay, on a few interfaces) is
 * 2–6 KB; this leaves room for a phone with many interfaces and no more.
 */
export const SDP_MAX = 16 * 1024;

/** The largest request body, SDP and its JSON wrapping. */
export const BODY_MAX = SDP_MAX + 1024;

/**
 * Codes are read aloud and typed on phones: no 0/O or 1/I/L to confuse.
 * 31 letters and digits, six of them: ~887 million codes, against at most a
 * few thousand rooms alive at once and a per-IP limit on lookups.
 */
export const CODE_ALPHABET = "23456789ABCDEFGHJKMNPQRSTUVWXYZ";
export const CODE_LENGTH = 6;

export function newCode(random: (n: number) => Uint8Array = randomBytes): string {
  // Rejection sampling keeps every letter equally likely (256 % 31 != 0).
  const limit = 256 - (256 % CODE_ALPHABET.length);
  let out = "";
  while (out.length < CODE_LENGTH) {
    for (const b of random(CODE_LENGTH * 2)) {
      if (b < limit && out.length < CODE_LENGTH) out += CODE_ALPHABET[b % CODE_ALPHABET.length];
    }
  }
  return out;
}

/** A secret only one side holds, so nobody who guesses a code can act as it. */
export function newToken(random: (n: number) => Uint8Array = randomBytes): string {
  return Array.from(random(16), (b) => b.toString(16).padStart(2, "0")).join("");
}

function randomBytes(n: number): Uint8Array {
  return crypto.getRandomValues(new Uint8Array(n));
}

/** Normalises what a person typed: case, spaces and dashes do not matter. */
export function normaliseCode(raw: string): string | null {
  const c = raw.toUpperCase().replace(/[\s-]/g, "");
  if (c.length !== CODE_LENGTH) return null;
  for (const ch of c) if (!CODE_ALPHABET.includes(ch)) return null;
  return c;
}

// ── The room ────────────────────────────────────────────────────────────────

export type RoomState = {
  host: string;
  guest?: string;
  offer?: string;
  answer?: string;
  expires: number;
};

/** Where a room keeps itself: the Durable Object's storage, or a map in tests. */
export interface RoomStorage {
  load(): Promise<RoomState | undefined>;
  save(state: RoomState): Promise<void>;
  clear(): Promise<void>;
  /** Asks for [RoomCore.expire] to be called at [at] (a Durable Object alarm). */
  expireAt(at: number): Promise<void>;
}

export type Outcome<T> = { ok: true; value: T } | { ok: false; status: number; error: string };

const fail = (status: number, error: string): { ok: false; status: number; error: string } => ({ ok: false, status, error });

/**
 * The rules of one room, one per code.
 *
 * Single-use: once the host has the guest's answer the room is gone, and so
 * is the code. A room nobody finishes is cleared by its alarm. Calls that
 * wait (the host for an answer, a guest for an offer not yet posted) are
 * held in memory; the state they wait on is always in storage first, so an
 * evicted object loses only the wait, never the room.
 */
export class RoomCore {
  storage: RoomStorage;
  now: () => number;
  private waiters: Array<() => void> = [];

  /**
   * Bumped by every change. A wait passes the version it read the room at,
   * so a change that lands while that read was in flight is not missed.
   */
  private version = 0;

  constructor(storage: RoomStorage, now: () => number = Date.now) {
    this.storage = storage;
    this.now = now;
  }

  private async live(): Promise<RoomState | undefined> {
    const s = await this.storage.load();
    if (s && s.expires <= this.now()) {
      await this.storage.clear();
      return undefined;
    }
    return s;
  }

  private wake(): void {
    this.version++;
    const w = this.waiters;
    this.waiters = [];
    for (const f of w) f();
  }

  /**
   * Resolves true when the room changes, false after [ms]. Waits are timed
   * by the real clock: [now] is the room's own (expiry) clock, which tests
   * stop.
   */
  private changed(ms: number, since: number): Promise<boolean> {
    if (this.version !== since) return Promise.resolve(true);
    return new Promise((resolve) => {
      const timer = setTimeout(() => resolve(false), Math.max(0, ms));
      this.waiters.push(() => {
        clearTimeout(timer);
        resolve(true);
      });
    });
  }

  async create(host: string): Promise<Outcome<{ expires: number }>> {
    if (await this.live()) return fail(409, "code in use");
    const expires = this.now() + ROOM_TTL_MS;
    await this.storage.save({ host, expires });
    await this.storage.expireAt(expires);
    return { ok: true, value: { expires } };
  }

  /**
   * The host: posts its offer (once), then waits up to [hold] for the
   * answer. `answer: null` means "not yet, ask again".
   */
  async host(token: string, offer: string | undefined, hold: number): Promise<Outcome<{ answer: string | null }>> {
    let seen = this.version;
    let s = await this.live();
    if (!s) return fail(404, "no such room");
    if (s.host !== token) return fail(403, "not the host");
    if (offer !== undefined && s.offer === undefined) {
      s = { ...s, offer };
      await this.storage.save(s);
      this.wake();
    }
    const deadline = Date.now() + hold;
    let timedOut = false;
    for (;;) {
      if (s.answer !== undefined) {
        // Delivered: the room has done its job.
        await this.storage.clear();
        this.wake();
        return { ok: true, value: { answer: s.answer } };
      }
      if (timedOut) return { ok: true, value: { answer: null } };
      timedOut = !(await this.changed(deadline - Date.now(), seen));
      seen = this.version;
      const next = await this.live();
      if (!next) return fail(410, "room closed");
      s = next;
    }
  }

  /**
   * A guest: takes the offer, waiting up to [hold] if the host has not
   * posted it yet. The first guest to take it holds the room; later ones are
   * refused, so a code read out in a crowded room still pairs only two.
   */
  async join(guest: string, hold: number): Promise<Outcome<{ offer: string | null }>> {
    const deadline = Date.now() + hold;
    let timedOut = false;
    for (;;) {
      const seen = this.version;
      const s = await this.live();
      if (!s) return fail(404, "no such room");
      if (s.guest !== undefined) return fail(409, "already joined");
      if (s.offer !== undefined) {
        await this.storage.save({ ...s, guest });
        return { ok: true, value: { offer: s.offer } };
      }
      if (timedOut) return { ok: true, value: { offer: null } };
      timedOut = !(await this.changed(deadline - Date.now(), seen));
    }
  }

  async answer(guest: string, answer: string): Promise<Outcome<null>> {
    const s = await this.live();
    if (!s) return fail(404, "no such room");
    if (s.guest !== guest) return fail(403, "not the guest");
    if (s.answer !== undefined) return fail(409, "already answered");
    await this.storage.save({ ...s, answer });
    this.wake();
    return { ok: true, value: null };
  }

  /** The host gave up before anyone joined. */
  async close(token: string): Promise<Outcome<null>> {
    const s = await this.live();
    if (!s) return { ok: true, value: null };
    if (s.host !== token) return fail(403, "not the host");
    await this.storage.clear();
    this.wake();
    return { ok: true, value: null };
  }

  /** The alarm: the room outlived its code. */
  async expire(): Promise<void> {
    await this.storage.clear();
    this.wake();
  }
}

// ── TURN credentials ────────────────────────────────────────────────────────

export type IceServer = { urls: string[]; username?: string; credential?: string };

export const STUN: IceServer = { urls: ["stun:stun.cloudflare.com:3478"] };

/**
 * How long minted TURN credentials last. Long enough for a long seder of
 * learning; the relay is only used if the two cannot reach each other
 * directly, and is billed by bytes, not by the credential.
 */
export const TURN_TTL_S = 6 * 60 * 60;

/**
 * Short-lived TURN credentials from Cloudflare Realtime, for one pairing.
 *
 * Minted up front, inside a call the pairing makes anyway, rather than only
 * after a direct connection fails: ICE is gathered once, before the offer is
 * sent (no trickle), so a relay candidate must be in the offer from the start
 * or a failed pairing means a whole second exchange. ICE still prefers a
 * direct path; the relay carries bytes only when nothing else works.
 *
 * Without the secrets, or if Cloudflare is unreachable, STUN alone: two
 * readers behind ordinary home routers still connect.
 */
export async function mintIceServers(keyId: string | undefined, token: string | undefined, fetcher: typeof fetch = fetch): Promise<IceServer[]> {
  if (!keyId || !token) return [STUN];
  try {
    const r = await fetcher(`https://rtc.live.cloudflare.com/v1/turn/keys/${encodeURIComponent(keyId)}/credentials/generate-ice-servers`, {
      method: "POST",
      headers: { Authorization: `Bearer ${token}`, "Content-Type": "application/json" },
      body: JSON.stringify({ ttl: TURN_TTL_S }),
    });
    if (!r.ok) {
      console.error(JSON.stringify({ msg: "turn credentials refused", status: r.status }));
      return [STUN];
    }
    const body = (await r.json()) as { iceServers?: unknown };
    const servers = Array.isArray(body.iceServers) ? body.iceServers : body.iceServers ? [body.iceServers] : [];
    const out: IceServer[] = [];
    for (const s of servers as Array<{ urls?: unknown; username?: unknown; credential?: unknown }>) {
      const urls = (Array.isArray(s.urls) ? s.urls : [s.urls])
        .filter((u): u is string => typeof u === "string")
        // Port 53 is blocked by browsers and times out there; without trickle
        // ICE a timing-out server holds up the whole gathering.
        .filter((u) => !/:53(\?|$)/.test(u));
      if (urls.length === 0) continue;
      out.push({
        urls,
        ...(typeof s.username === "string" ? { username: s.username } : {}),
        ...(typeof s.credential === "string" ? { credential: s.credential } : {}),
      });
    }
    return out.length ? out : [STUN];
  } catch (err) {
    console.error(JSON.stringify({ msg: "turn credentials failed", error: String(err) }));
    return [STUN];
  }
}

// ── The router ──────────────────────────────────────────────────────────────

/** What a room looks like from the router: a Durable Object stub, or a RoomCore in tests. */
export interface RoomApi {
  create(host: string): Promise<Outcome<{ expires: number }>>;
  host(token: string, offer: string | undefined, hold: number): Promise<Outcome<{ answer: string | null }>>;
  join(guest: string, hold: number): Promise<Outcome<{ offer: string | null }>>;
  answer(guest: string, answer: string): Promise<Outcome<null>>;
  close(token: string): Promise<Outcome<null>>;
}

export type Deps = {
  room(code: string): RoomApi;
  /** False when [key] has used up its allowance (the Rate Limiting binding). */
  limit(kind: "create" | "join", key: string): Promise<boolean>;
  iceServers(): Promise<IceServer[]>;
  allowedOrigins: string;
  hold?: number;
  random?: (n: number) => Uint8Array;
};

function json(value: unknown, status: number, cors: Headers): Response {
  const h = new Headers(cors);
  h.set("Content-Type", "application/json; charset=utf-8");
  h.set("Cache-Control", "no-store");
  return new Response(JSON.stringify(value), { status, headers: h });
}

/**
 * CORS for these routes. Nothing here is credentialed — no cookies, the
 * tokens travel in the body — so the exact origin is echoed without
 * Allow-Credentials, and only POST is offered.
 */
function corsFor(request: Request): Headers {
  const h = new Headers({ Vary: "Origin" });
  const origin = request.headers.get("Origin");
  if (!origin || origin.toLowerCase() === new URL(request.url).origin.toLowerCase()) return h;
  h.set("Access-Control-Allow-Origin", origin);
  h.set("Access-Control-Allow-Methods", "POST, OPTIONS");
  h.set("Access-Control-Allow-Headers", "Content-Type");
  h.set("Access-Control-Max-Age", "86400");
  return h;
}

async function readBody(request: Request): Promise<Record<string, unknown> | string> {
  const declared = Number(request.headers.get("Content-Length") ?? "0");
  if (declared > BODY_MAX) return "body too large";
  let text: string;
  try {
    text = await request.text();
  } catch {
    return "unreadable body";
  }
  if (text.length > BODY_MAX) return "body too large";
  if (text.trim() === "") return {};
  try {
    const v = JSON.parse(text);
    return typeof v === "object" && v !== null && !Array.isArray(v) ? (v as Record<string, unknown>) : "expected a JSON object";
  } catch {
    return "body is not JSON";
  }
}

/** An SDP description, checked for shape and size before it is stored. */
function sdpOf(v: unknown): string | null {
  return typeof v === "string" && v.startsWith("v=0") && v.length <= SDP_MAX ? v : null;
}

function tokenOf(v: unknown): string | null {
  return typeof v === "string" && /^[0-9a-f]{32}$/.test(v) ? v : null;
}

const fromOutcome = <T>(o: Outcome<T>, cors: Headers, ok: (v: T) => unknown): Response =>
  o.ok ? (o.value === null ? new Response(null, { status: 204, headers: cors }) : json(ok(o.value), 200, cors)) : json({ error: o.error }, o.status, cors);

/**
 * /together/rooms[/CODE/(host|join|answer|close)].
 *
 * Origins: same as the proxy's rule (originAllowed). A browser on another
 * site is refused unless listed in ALLOWED_ORIGINS; a native app sends no
 * Origin at all and is let through — it is not a browser acting for someone
 * else, and there are no cookies here to borrow. What stops a script from
 * churning rooms is the per-IP limit on creating rooms and on looking codes
 * up, the size caps, and rooms that expire on their own.
 */
export async function handleTogether(request: Request, deps: Deps): Promise<Response> {
  const self = new URL(request.url).origin;
  if (!originAllowed(request.headers.get("Origin"), self, deps.allowedOrigins)) {
    return new Response("origin not allowed", { status: 403, headers: { Vary: "Origin" } });
  }
  const cors = corsFor(request);
  if (request.method === "OPTIONS") return new Response(null, { status: 204, headers: cors });
  if (request.method !== "POST") {
    cors.set("Allow", "POST, OPTIONS");
    return json({ error: "use POST" }, 405, cors);
  }

  const path = new URL(request.url).pathname.replace(/\/+$/, "");
  const ip = request.headers.get("CF-Connecting-IP") ?? "unknown";
  const hold = deps.hold ?? HOLD_MS;

  const body = await readBody(request);
  if (typeof body === "string") return json({ error: body }, body === "body too large" ? 413 : 400, cors);

  if (path === "/together/rooms") {
    if (!(await deps.limit("create", ip))) return json({ error: "too many rooms; try again in a minute" }, 429, cors);
    const token = newToken(deps.random);
    // A clash with a live room is vanishingly rare; try a few codes.
    for (let i = 0; i < 4; i++) {
      const code = newCode(deps.random);
      const created = await deps.room(code).create(token);
      if (created.ok) {
        return json({ code, token, expires: created.value.expires, iceServers: await deps.iceServers() }, 201, cors);
      }
      if (created.status !== 409) return json({ error: created.error }, created.status, cors);
    }
    return json({ error: "no free code" }, 503, cors);
  }

  const m = /^\/together\/rooms\/([^/]+)\/(host|join|answer|close)$/.exec(path);
  if (!m) return json({ error: "not found" }, 404, cors);
  const action = m[2];
  // Every code looked up counts against the caller, found or not, so the
  // code space cannot be walked from one address.
  if (action === "join" && !(await deps.limit("join", ip))) return json({ error: "too many attempts; try again in a minute" }, 429, cors);
  const code = normaliseCode(decodeURIComponent(m[1]));
  if (!code) return json({ error: "no such room" }, 404, cors);
  const room = deps.room(code);

  switch (action) {
    case "host": {
      const token = tokenOf(body.token);
      if (!token) return json({ error: "missing token" }, 400, cors);
      let offer: string | undefined;
      if (body.offer !== undefined) {
        const sdp = sdpOf(body.offer);
        if (!sdp) return json({ error: "bad offer" }, 400, cors);
        offer = sdp;
      }
      return fromOutcome(await room.host(token, offer, hold), cors, (v) => v);
    }
    case "join": {
      const guest = tokenOf(body.token) ?? newToken(deps.random);
      const joined = await room.join(guest, hold);
      if (!joined.ok) return json({ error: joined.error }, joined.status, cors);
      if (joined.value.offer === null) return json({ offer: null }, 200, cors);
      return json({ offer: joined.value.offer, token: guest, iceServers: await deps.iceServers() }, 200, cors);
    }
    case "answer": {
      const guest = tokenOf(body.token);
      const sdp = sdpOf(body.answer);
      if (!guest || !sdp) return json({ error: "missing token or answer" }, 400, cors);
      return fromOutcome(await room.answer(guest, sdp), cors, (v) => v);
    }
    default: {
      const token = tokenOf(body.token);
      if (!token) return json({ error: "missing token" }, 400, cors);
      return fromOutcome(await room.close(token), cors, (v) => v);
    }
  }
}
