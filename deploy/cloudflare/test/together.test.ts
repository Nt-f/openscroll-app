// The learn-together rooms and router, without the Workers runtime: rooms
// are RoomCore over a map, the rate limiter a counter, fetch a stub.
import { test } from "node:test";
import assert from "node:assert/strict";
import {
  CODE_ALPHABET,
  CODE_LENGTH,
  HOLD_MS,
  ROOM_TTL_MS,
  RoomCore,
  SDP_MAX,
  STUN,
  handleTogether,
  mintIceServers,
  newCode,
  normaliseCode,
  type Deps,
  type RoomState,
  type RoomStorage,
} from "../together/src/together.ts";

const OFFER = "v=0\r\no=- 1 2 IN IP4 127.0.0.1\r\ns=-\r\n";
const ANSWER = "v=0\r\no=- 3 4 IN IP4 127.0.0.1\r\ns=-\r\n";
const HOST = "a".repeat(32);
const GUEST = "b".repeat(32);

class MemoryStorage implements RoomStorage {
  state: RoomState | undefined;
  alarm: number | undefined;
  async load() {
    return this.state;
  }
  async save(s: RoomState) {
    this.state = s;
  }
  async clear() {
    this.state = undefined;
    this.alarm = undefined;
  }
  async expireAt(at: number) {
    this.alarm = at;
  }
}

function room(now = () => 1_000) {
  const storage = new MemoryStorage();
  return { storage, core: new RoomCore(storage, now) };
}

// ── Room lifecycle ──────────────────────────────────────────────────────────

test("room: offer, join, answer, delivered, gone", async () => {
  const { core, storage } = room();
  assert.deepEqual(await core.create(HOST), { ok: true, value: { expires: 1_000 + ROOM_TTL_MS } });
  assert.equal(storage.alarm, 1_000 + ROOM_TTL_MS);

  // The host posts its offer and waits; the guest takes it and answers.
  const waiting = core.host(HOST, OFFER, 5_000);
  const joined = await core.join(GUEST, 5_000);
  assert.deepEqual(joined, { ok: true, value: { offer: OFFER } });
  assert.deepEqual(await core.answer(GUEST, ANSWER), { ok: true, value: null });
  assert.deepEqual(await waiting, { ok: true, value: { answer: ANSWER } });

  // Single use: the code is spent.
  assert.equal(storage.state, undefined);
  assert.equal((await core.join("c".repeat(32), 0)).ok, false);
});

test("room: host's wait times out as 'not yet', and a second wait collects", async () => {
  const { core } = room();
  await core.create(HOST);
  assert.deepEqual(await core.host(HOST, OFFER, 5), { ok: true, value: { answer: null } });
  await core.join(GUEST, 0);
  await core.answer(GUEST, ANSWER);
  assert.deepEqual(await core.host(HOST, undefined, 5), { ok: true, value: { answer: ANSWER } });
});

test("room: a guest early for the offer waits for it", async () => {
  const { core } = room();
  await core.create(HOST);
  const early = core.join(GUEST, 5_000);
  const host = core.host(HOST, OFFER, 5_000);
  assert.deepEqual(await early, { ok: true, value: { offer: OFFER } });
  await core.answer(GUEST, ANSWER);
  assert.deepEqual(await host, { ok: true, value: { answer: ANSWER } });
});

test("room: only one guest, only the host, only one answer", async () => {
  const { core } = room();
  await core.create(HOST);
  assert.equal((await core.host("f".repeat(32), OFFER, 0)).ok, false);
  await core.host(HOST, OFFER, 0);
  await core.join(GUEST, 0);
  const second = await core.join("c".repeat(32), 0);
  assert.deepEqual(second, { ok: false, status: 409, error: "already joined" });
  assert.deepEqual(await core.answer("c".repeat(32), ANSWER), { ok: false, status: 403, error: "not the guest" });
  await core.answer(GUEST, ANSWER);
  assert.deepEqual(await core.answer(GUEST, ANSWER), { ok: false, status: 409, error: "already answered" });
  // The offer is posted once; a second offer does not replace it.
  assert.equal((await core.create(HOST)).ok, false);
});

test("room: expires by its alarm and by its clock", async () => {
  let now = 1_000;
  const { core, storage } = room(() => now);
  await core.create(HOST);
  await core.expire();
  assert.equal(storage.state, undefined);
  assert.equal((await core.join(GUEST, 0)).ok, false);

  // An alarm that has not run yet: the clock alone retires the room.
  await core.create(HOST);
  await core.host(HOST, OFFER, 0);
  now += ROOM_TTL_MS + 1;
  assert.deepEqual(await core.join(GUEST, 0), { ok: false, status: 404, error: "no such room" });
});

test("room: the host closing wakes a waiting guest", async () => {
  const { core } = room();
  await core.create(HOST);
  const waiting = core.join(GUEST, 5_000);
  await core.close(HOST);
  assert.deepEqual(await waiting, { ok: false, status: 404, error: "no such room" });
});

// ── Codes ───────────────────────────────────────────────────────────────────

test("codes: six unambiguous characters, typed any way", () => {
  for (let i = 0; i < 200; i++) {
    const c = newCode();
    assert.equal(c.length, CODE_LENGTH);
    for (const ch of c) assert.ok(CODE_ALPHABET.includes(ch));
  }
  assert.equal(normaliseCode("ab3-k7qx"), null); // seven
  assert.equal(normaliseCode(" ab3 k7x "), "AB3K7X");
  assert.equal(normaliseCode("AB0K7X"), null); // zero is not in the alphabet
});

// ── TURN ────────────────────────────────────────────────────────────────────

test("turn: credentials minted with the key, port 53 dropped", async () => {
  let seen: { url: string; init: RequestInit } | undefined;
  const fetcher = (async (url: string, init: RequestInit) => {
    seen = { url, init };
    return new Response(
      JSON.stringify({
        iceServers: [
          { urls: ["stun:stun.cloudflare.com:3478", "stun:stun.cloudflare.com:53"] },
          { urls: ["turn:turn.cloudflare.com:3478?transport=udp", "turn:turn.cloudflare.com:53?transport=udp", "turns:turn.cloudflare.com:443?transport=tcp"], username: "u", credential: "c" },
        ],
      }),
      { status: 201 },
    );
  }) as unknown as typeof fetch;
  const servers = await mintIceServers("KEY", "TOKEN", fetcher);
  assert.equal(seen!.url, "https://rtc.live.cloudflare.com/v1/turn/keys/KEY/credentials/generate-ice-servers");
  assert.equal(seen!.init.method, "POST");
  assert.equal((seen!.init.headers as Record<string, string>).Authorization, "Bearer TOKEN");
  assert.ok(JSON.parse(seen!.init.body as string).ttl > 0);
  assert.deepEqual(servers, [
    { urls: ["stun:stun.cloudflare.com:3478"] },
    { urls: ["turn:turn.cloudflare.com:3478?transport=udp", "turns:turn.cloudflare.com:443?transport=tcp"], username: "u", credential: "c" },
  ]);
});

test("turn: no secrets, a refusal or an outage give STUN alone", async () => {
  let calls = 0;
  const never = (async () => {
    calls++;
    return new Response("{}");
  }) as unknown as typeof fetch;
  assert.deepEqual(await mintIceServers(undefined, "t", never), [STUN]);
  assert.equal(calls, 0);
  const refused = (async () => new Response("no", { status: 401 })) as unknown as typeof fetch;
  assert.deepEqual(await mintIceServers("k", "t", refused), [STUN]);
  const down = (async () => {
    throw new Error("offline");
  }) as unknown as typeof fetch;
  assert.deepEqual(await mintIceServers("k", "t", down), [STUN]);
});

// ── Router ──────────────────────────────────────────────────────────────────

function deps(overrides: Partial<Deps> = {}) {
  const rooms = new Map<string, RoomCore>();
  const counts = new Map<string, number>();
  let iceCalls = 0;
  const d: Deps = {
    room: (code) => {
      let r = rooms.get(code);
      if (!r) rooms.set(code, (r = new RoomCore(new MemoryStorage())));
      return r;
    },
    limit: async (kind, key) => {
      const k = `${kind}:${key}`;
      counts.set(k, (counts.get(k) ?? 0) + 1);
      return counts.get(k)! <= (kind === "create" ? 2 : 3);
    },
    iceServers: async () => {
      iceCalls++;
      return [STUN];
    },
    allowedOrigins: "",
    hold: 20,
    ...overrides,
  };
  return { d, rooms, ice: () => iceCalls };
}

const BASE = "https://reader.example";
function post(path: string, body?: unknown, headers: Record<string, string> = {}) {
  return new Request(BASE + path, {
    method: "POST",
    headers: { "Content-Type": "application/json", "CF-Connecting-IP": "203.0.113.7", ...headers },
    body: body === undefined ? undefined : JSON.stringify(body),
  });
}

test("router: a whole pairing in four calls", async () => {
  const { d, ice } = deps();
  const created = await handleTogether(post("/together/rooms"), d);
  assert.equal(created.status, 201);
  const { code, token, iceServers } = (await created.json()) as { code: string; token: string; iceServers: unknown };
  assert.deepEqual(iceServers, [STUN]);

  const hosting = handleTogether(post(`/together/rooms/${code}/host`, { token, offer: OFFER }), { ...d, hold: 5_000 });
  // The guest types it in lower case with a dash.
  const typed = `${code.slice(0, 3)}-${code.slice(3)}`.toLowerCase();
  const joined = await handleTogether(post(`/together/rooms/${typed}/join`, {}), { ...d, hold: 5_000 });
  assert.equal(joined.status, 200);
  const j = (await joined.json()) as { offer: string; token: string };
  assert.equal(j.offer, OFFER);
  const answered = await handleTogether(post(`/together/rooms/${code}/answer`, { token: j.token, answer: ANSWER }), d);
  assert.equal(answered.status, 204);
  const host = await hosting;
  assert.deepEqual(await host.json(), { answer: ANSWER });
  // ICE servers for both sides, inside calls the pairing makes anyway.
  assert.equal(ice(), 2);
});

test("router: room creation is rate limited per address", async () => {
  const { d } = deps();
  assert.equal((await handleTogether(post("/together/rooms"), d)).status, 201);
  assert.equal((await handleTogether(post("/together/rooms"), d)).status, 201);
  assert.equal((await handleTogether(post("/together/rooms"), d)).status, 429);
  // Another address is not held up.
  assert.equal((await handleTogether(post("/together/rooms", undefined, { "CF-Connecting-IP": "198.51.100.1" }), d)).status, 201);
});

test("router: wrong codes count against the caller", async () => {
  const { d } = deps();
  for (let i = 0; i < 3; i++) assert.equal((await handleTogether(post("/together/rooms/ZZZZZZ/join", {}), d)).status, 404);
  assert.equal((await handleTogether(post("/together/rooms/ZZZZZZ/join", {}), d)).status, 429);
});

test("router: size and shape caps", async () => {
  const { d } = deps();
  const { code, token } = (await (await handleTogether(post("/together/rooms"), d)).json()) as { code: string; token: string };
  const huge = "v=0\r\n" + "a=x\r\n".repeat(SDP_MAX / 5);
  assert.equal((await handleTogether(post(`/together/rooms/${code}/host`, { token, offer: huge }), d)).status, 413);
  assert.equal((await handleTogether(post(`/together/rooms/${code}/host`, { token, offer: "not sdp" }), d)).status, 400);
  assert.equal((await handleTogether(post(`/together/rooms/${code}/host`, { token: "short", offer: OFFER }), d)).status, 400);
  const bad = new Request(BASE + `/together/rooms/${code}/host`, { method: "POST", body: "{nope" });
  assert.equal((await handleTogether(bad, d)).status, 400);
  assert.equal((await handleTogether(new Request(BASE + "/together/rooms"), d)).status, 405);
  assert.equal((await handleTogether(post("/together/elsewhere"), d)).status, 404);
});

test("router: origins as for the proxy; native apps send none", async () => {
  const { d } = deps();
  // No Origin: a native app.
  assert.equal((await handleTogether(post("/together/rooms"), d)).status, 201);
  // Same origin: the web build.
  const same = await handleTogether(post("/together/rooms", undefined, { Origin: BASE }), d);
  assert.equal(same.status, 201);
  assert.equal(same.headers.get("Access-Control-Allow-Origin"), null);
  // Another site: refused unless listed.
  assert.equal((await handleTogether(post("/together/rooms", undefined, { Origin: "https://evil.example" }), d)).status, 403);
  const listed = { ...d, allowedOrigins: "http://localhost:8080" };
  const pre = await handleTogether(new Request(BASE + "/together/rooms", { method: "OPTIONS", headers: { Origin: "http://localhost:8080" } }), listed);
  assert.equal(pre.status, 204);
  assert.equal(pre.headers.get("Access-Control-Allow-Origin"), "http://localhost:8080");
  // Nothing here is credentialed.
  assert.equal(pre.headers.get("Access-Control-Allow-Credentials"), null);
});

test("router: HOLD_MS stays under Cloudflare's 100 s idle cut-off", () => {
  assert.ok(HOLD_MS < 90_000);
});
