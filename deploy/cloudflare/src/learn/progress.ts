// POST /learn/progress — a reader's Learn progress, synced across devices.
//
// Local first: every device keeps the whole of its progress and works
// offline; this only reconciles. One row per counted key (`f:<form>` or
// `l:<lemma>`, bare Hebrew letters) per anonymous account (see account.ts),
// merged so that the order in which devices sync does not matter:
//
//   seen, asked   only ever grow, so they merge by MAX. Strength is derived
//                 (seen − 2·asked) rather than stored, which is what keeps a
//                 "−2 for asking" from being undone by another device's
//                 larger count.
//   ivl, due      the spaced-repetition schedule: last write wins, by `t`
//                 (the device's clock when it changed them).
//   last          the latest sighting: MAX.
//
// Starting over cannot be expressed by merging (a MAX never goes down), so an
// account has an epoch. A device that resets bumps its epoch; the server
// drops the old rows when it sees the higher one, and tells a device still on
// a lower epoch to drop its own. Calibration travels the same way, as one
// small opaque document, last write wins.
//
// Nothing here is publisher text: keys are vocabulary, values are numbers.

import { plausibleToken, resolveAccount, type Fetcher } from "./account.ts";
import { readLimited, type KvLike } from "./segments.ts";
import { clientIp, type Limiter } from "./ratelimit.ts";

export const MAX_PUSH = 500;
export const PAGE = 2000;
export const MAX_PROGRESS_BODY = 128 * 1024;
export const MAX_CALIBRATION_CHARS = 2048;

/** The D1 surface this uses, so tests can run it on node:sqlite. */
export interface D1Like {
  prepare(sql: string): D1StatementLike;
  batch(statements: D1StatementLike[]): Promise<unknown>;
}
export interface D1StatementLike {
  bind(...values: unknown[]): D1StatementLike;
  run(): Promise<unknown>;
  all<T = Record<string, unknown>>(): Promise<{ results: T[] }>;
  first<T = Record<string, unknown>>(): Promise<T | null>;
}

export interface Entry {
  k: string;
  seen: number;
  asked: number;
  ivl: number;
  due: number;
  last: number;
  t: number;
}

export const SCHEMA = [
  `CREATE TABLE IF NOT EXISTS learn_progress (
    anon TEXT NOT NULL, k TEXT NOT NULL,
    seen INTEGER NOT NULL DEFAULT 0, asked INTEGER NOT NULL DEFAULT 0,
    ivl REAL NOT NULL DEFAULT 0, due INTEGER NOT NULL DEFAULT 0,
    last INTEGER NOT NULL DEFAULT 0, t INTEGER NOT NULL DEFAULT 0,
    srv INTEGER NOT NULL,
    PRIMARY KEY (anon, k))`,
  `CREATE INDEX IF NOT EXISTS learn_progress_srv ON learn_progress (anon, srv)`,
  `CREATE TABLE IF NOT EXISTS learn_account (
    anon TEXT PRIMARY KEY, epoch INTEGER NOT NULL DEFAULT 0,
    calib TEXT, calib_t INTEGER NOT NULL DEFAULT 0)`,
];

// One statement for a whole push: the rows go in as one JSON array and
// json_each spreads them out. D1 counts every statement of a batch against
// the invocation's query limit (50 on the Free plan), so a statement per row
// would cap a push at a few dozen words.
//
// Every assignment in an SQLite UPDATE reads the row's OLD values, so the
// CASEs compare the incoming `t` with the stored one, not with a t already
// replaced. Mirrors mergeEntry below; the tests hold the two to each other.
// (`WHERE true` is SQLite's required disambiguation of INSERT…SELECT…ON CONFLICT.)
const UPSERT = `INSERT INTO learn_progress (anon, k, seen, asked, ivl, due, last, t, srv)
  SELECT ?1, json_extract(value, '$.k'), json_extract(value, '$.seen'), json_extract(value, '$.asked'),
         json_extract(value, '$.ivl'), json_extract(value, '$.due'), json_extract(value, '$.last'),
         json_extract(value, '$.t'), ?2 + key
  FROM json_each(?3) WHERE true
  ON CONFLICT (anon, k) DO UPDATE SET
    seen = max(seen, excluded.seen),
    asked = max(asked, excluded.asked),
    ivl = CASE WHEN excluded.t > t THEN excluded.ivl ELSE ivl END,
    due = CASE WHEN excluded.t > t THEN excluded.due ELSE due END,
    last = max(last, excluded.last),
    t = max(t, excluded.t),
    srv = excluded.srv`;

/** The merge, as the client also performs it (core/learn_model.dart). */
export function mergeEntry(a: Entry, b: Entry): Entry {
  const newer = b.t > a.t ? b : a;
  return {
    k: a.k,
    seen: Math.max(a.seen, b.seen),
    asked: Math.max(a.asked, b.asked),
    ivl: newer.ivl,
    due: newer.due,
    last: Math.max(a.last, b.last),
    t: Math.max(a.t, b.t),
  };
}

const KEY = /^[fl]:[א-ת]{1,30}$/;
const int = (v: unknown, max: number) => (typeof v === "number" && Number.isFinite(v) ? Math.max(0, Math.min(max, Math.floor(v))) : 0);

/** One pushed entry, validated; null to drop it. */
export function cleanEntry(raw: unknown): Entry | null {
  if (!raw || typeof raw !== "object") return null;
  const e = raw as Record<string, unknown>;
  if (typeof e.k !== "string" || !KEY.test(e.k)) return null;
  const ivl = typeof e.ivl === "number" && Number.isFinite(e.ivl) ? Math.max(0, Math.min(3650, e.ivl)) : 0;
  const year3000 = 32_503_680_000_000;
  return {
    k: e.k,
    seen: int(e.seen, 1_000_000),
    asked: int(e.asked, 1_000_000),
    ivl,
    due: int(e.due, year3000),
    last: int(e.last, year3000),
    t: int(e.t, year3000),
  };
}

export interface ProgressDeps {
  db: D1Like | null;
  secret: string;
  cache: KvLike | null;
  limitAccount: Limiter;
  limitAny: Limiter;
  fetcher?: Fetcher;
  now?: () => number;
}

function json(value: unknown, status = 200): Response {
  return new Response(JSON.stringify(value), {
    status,
    headers: { "Content-Type": "application/json; charset=utf-8", "Cache-Control": "no-store" },
  });
}

const schemaReady = new WeakMap<D1Like, Promise<void>>();
/** Creates the tables on first use, once per isolate: no migration step to forget. */
export function ensureSchema(db: D1Like): Promise<void> {
  let ready = schemaReady.get(db);
  if (!ready) {
    ready = db.batch(SCHEMA.map((s) => db.prepare(s))).then(
      () => {},
      (err) => {
        schemaReady.delete(db);
        throw err;
      },
    );
    schemaReady.set(db, ready);
  }
  return ready;
}

export async function learnProgress(request: Request, deps: ProgressDeps): Promise<Response> {
  if (request.method !== "POST") return new Response("use POST", { status: 405, headers: { Allow: "POST" } });
  if (!deps.db || !deps.secret) return json({ error: "progress sync is not configured on this server" }, 503);

  const ip = clientIp(request);
  if (!(await deps.limitAny.allow(ip))) return json({ error: "too many requests" }, 429);

  const token = request.headers.get("X-Artscroll-Device");
  if (!plausibleToken(token)) return json({ error: "no device session" }, 401);

  const body = await readLimited(request, MAX_PROGRESS_BODY);
  if (body === null) return json({ error: "request too large" }, 413);
  let raw: Record<string, unknown>;
  try {
    raw = JSON.parse(body);
    if (!raw || typeof raw !== "object") throw new Error();
  } catch {
    return json({ error: "bad JSON" }, 400);
  }
  const pushed = Array.isArray(raw.entries) ? raw.entries : [];
  if (pushed.length > MAX_PUSH) return json({ error: `at most ${MAX_PUSH} entries per request` }, 413);

  // The store is asked only after the cheap checks, and only within budget:
  // each verification is a request to ArtScroll made on the caller's behalf.
  // A token already verified (KV) costs nothing against that budget.
  const anon = await resolveAccount(token, deps.secret, deps.cache, deps.fetcher, () => deps.limitAccount.allow(ip), raw.fresh === true);
  if (anon === undefined) return json({ error: "too many requests" }, 429);
  if (!anon) return json({ error: "this device is not linked to an ArtScroll account" }, 403);

  const db = deps.db;
  await ensureSchema(db);
  const now = deps.now ?? Date.now;

  const account = (await db.prepare(`SELECT epoch, calib, calib_t FROM learn_account WHERE anon = ?`).bind(anon).first<{ epoch: number; calib: string | null; calib_t: number }>()) ?? {
    epoch: 0,
    calib: null,
    calib_t: 0,
  };
  // The epoch a device sends means something only for the account it last
  // synced as. A device that never synced (or synced as someone else) and
  // pressed "start over" must not wipe this account's progress, so its
  // epoch is taken as the account's own.
  const tag = anon.slice(0, 16);
  const clientEpoch = raw.account === tag ? int(raw.epoch, 1_000_000) : account.epoch;
  let since = int(raw.since, Number.MAX_SAFE_INTEGER);
  let reset = false;
  let epoch = account.epoch;
  let calib = account.calib;
  let calibT = account.calib_t;

  const writes: D1StatementLike[] = [];
  if (clientEpoch > account.epoch) {
    // This device started over: the account's old progress goes.
    writes.push(db.prepare(`DELETE FROM learn_progress WHERE anon = ?`).bind(anon));
    epoch = clientEpoch;
    calib = null;
    calibT = 0;
  }

  if (clientEpoch < account.epoch) {
    // Another device started over since this one last synced: what this one
    // holds is from before, and it is told to drop it and take everything.
    reset = true;
    since = 0;
  } else {
    const clean = pushed.map(cleanEntry).filter((e): e is Entry => e !== null);
    // A key twice in one push would hit the same row twice in one statement;
    // merged here instead, as the row would have merged them.
    const byKey = new Map<string, Entry>();
    for (const e of clean) byKey.set(e.k, byKey.has(e.k) ? mergeEntry(byKey.get(e.k)!, e) : e);
    if (byKey.size > 0) writes.push(db.prepare(UPSERT).bind(anon, now() * 1000, JSON.stringify([...byKey.values()])));
    const c = raw.calib as { t?: unknown; data?: unknown } | undefined;
    if (c && typeof c.data === "string" && c.data.length <= MAX_CALIBRATION_CHARS) {
      const t = int(c.t, Number.MAX_SAFE_INTEGER);
      if (t > calibT) {
        calib = c.data;
        calibT = t;
      }
    }
  }
  writes.push(
    db
      .prepare(
        `INSERT INTO learn_account (anon, epoch, calib, calib_t) VALUES (?, ?, ?, ?)
         ON CONFLICT (anon) DO UPDATE SET epoch = excluded.epoch, calib = excluded.calib, calib_t = excluded.calib_t`,
      )
      .bind(anon, epoch, calib, calibT),
  );
  await db.batch(writes);

  const { results } = await db
    .prepare(`SELECT k, seen, asked, ivl, due, last, t, srv FROM learn_progress WHERE anon = ? AND srv > ? ORDER BY srv LIMIT ?`)
    .bind(anon, since, PAGE)
    .all<Entry & { srv: number }>();
  const cursor = results.length ? results[results.length - 1].srv : since;
  return json({
    account: tag,
    epoch,
    reset,
    cursor,
    more: results.length === PAGE,
    entries: results.map(({ srv: _srv, ...e }) => e),
    calib: calib === null ? null : { t: calibT, data: calib },
  });
}
