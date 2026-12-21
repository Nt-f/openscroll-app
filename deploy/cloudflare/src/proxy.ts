// The OpenScroll proxy as a Cloudflare Pages Function.
//
// A port of ../../../proxy/main.go for the web build: same routes, same
// header and cookie handling, so a reader behaves identically whether the app
// is served by the Go binary or by Pages. Native apps never come here — they
// have no CORS problem and talk to ArtScroll directly.
//
// It is not a general-purpose proxy. Upstreams are fixed below and a caller
// cannot name a destination, so this cannot be used as an open relay.
//
//   /api, /store-restore.php  ->  app.artscroll.com
//   /store/*                  ->  inappstore.artscroll.com
//   /api/batch                ->  many /api calls in one round trip (ours)
//   /store-logout             ->  expires the store cookies (ours)
//
// Kept free of Workers-only globals so the pure parts can be unit-tested with
// plain Node (see ../test).

export const APP_HOST = "https://app.artscroll.com";
export const STORE_HOST = "https://inappstore.artscroll.com";

const UPSTREAMS: ReadonlyArray<{ prefix: string; host: string }> = [
  { prefix: "/api", host: APP_HOST },
  { prefix: "/store-restore.php", host: APP_HOST },
  { prefix: "/store", host: STORE_HOST },
];

/** Cookies the store flow sets; a logout expires all of them. */
export const STORE_COOKIES = ["artscroll-session", "XSRF-TOKEN", "device_token"];

/** Mirrors `claims` in main.go: the table mixes a file and whole trees. */
function claims(prefix: string, path: string): boolean {
  return path === prefix || path.startsWith(prefix + "/") || path.startsWith(prefix);
}

/** The host a path is forwarded to, or "" when it is not proxied. */
export function upstreamFor(path: string): string {
  let host = "";
  let longest = -1;
  for (const u of UPSTREAMS) {
    if (claims(u.prefix, path) && u.prefix.length > longest) {
      host = u.host;
      longest = u.prefix.length;
    }
  }
  return host;
}

// ── Origins and CORS ─────────────────────────────────────────────────────────

/**
 * Whether a browser origin may call the proxy.
 *
 * Same-origin is always allowed: that is every request when the app is served
 * from this Pages project. Other origins only when listed in ALLOWED_ORIGINS
 * ("*" allows any). Unlike the Go binary's default of allowing any origin,
 * a public deployment stays same-origin unless told otherwise, because an
 * open credentialed proxy lets any website act with a reader's store cookies.
 * No Origin at all (curl, a health check) is not a cross-origin browser call.
 */
export function originAllowed(origin: string | null, self: string, allowList: string): boolean {
  if (!origin) return true;
  if (origin.toLowerCase() === self.toLowerCase()) return true;
  const list = allowList
    .split(",")
    .map((o) => o.trim().replace(/\/$/, ""))
    .filter(Boolean);
  return list.includes("*") || list.some((o) => o.toLowerCase() === origin.toLowerCase());
}

const ALLOWED_HEADERS = [
  "Content-Type",
  "Authorization",
  "X-Artscroll-Device",
  "X-XSRF-TOKEN",
  "X-Inertia",
  "X-Inertia-Version",
  "X-Requested-With",
].join(", ");

/** CORS headers for a real cross-origin request; none for same-origin. */
export function corsHeaders(request: Request, self: string): Headers {
  const h = new Headers();
  const origin = request.headers.get("Origin");
  if (!origin || origin.toLowerCase() === self.toLowerCase()) return h;
  // The exact origin, never "*": the store endpoints are credentialed.
  h.set("Access-Control-Allow-Origin", origin);
  h.set("Access-Control-Allow-Credentials", "true");
  h.set("Access-Control-Allow-Methods", "GET, POST, OPTIONS");
  h.set("Access-Control-Allow-Headers", request.headers.get("Access-Control-Request-Headers") || ALLOWED_HEADERS);
  h.set("Access-Control-Max-Age", "86400");
  return h;
}

// ── Response rewriting (denyCaching / rewriteCookies / rewriteLocation) ─────

/** Nothing proxied may be stored by a shared cache: it is all credentialed. */
export function denyCaching(h: Headers): void {
  h.set("Cache-Control", "no-store");
  h.delete("Expires");
  h.append("Vary", "Cookie, X-Artscroll-Device");
}

/** Upstream cookies made usable on this origin: host-only, SameSite=None, Secure. */
export function rewriteCookie(cookie: string): string {
  let c = cookie.replace(/;\s*domain=[^;]*/gi, "").replace(/;\s*samesite=[^;]*/gi, "");
  c += "; SameSite=None";
  if (!/;\s*secure/i.test(c)) c += "; Secure";
  return c;
}

/**
 * A redirect back to a host this proxy forwards to is reduced to a path, so
 * the browser follows it through the proxy instead of to an origin with no
 * CORS headers. Anything else is left absolute.
 */
export function rewriteLocation(location: string): string {
  let u: URL;
  try {
    u = new URL(location);
  } catch {
    return location; // relative already
  }
  const target = upstreamFor(u.pathname);
  if (!target || new URL(target).hostname.toLowerCase() !== u.hostname.toLowerCase()) return location;
  const rel = u.pathname + u.search + u.hash;
  if (!rel || rel.startsWith("//")) return location;
  return rel;
}

const UPSTREAM_CORS = [
  "Access-Control-Allow-Origin",
  "Access-Control-Allow-Credentials",
  "Access-Control-Allow-Methods",
  "Access-Control-Allow-Headers",
  "Access-Control-Expose-Headers",
];

/** Headers of an upstream response, rewritten for this origin. */
export function rewriteResponseHeaders(upstream: Headers): Headers {
  const h = new Headers();
  upstream.forEach((value, key) => {
    if (key.toLowerCase() === "set-cookie") return; // handled below, one by one
    h.append(key, value);
  });
  for (const name of UPSTREAM_CORS) h.delete(name);
  for (const c of upstream.getSetCookie()) h.append("Set-Cookie", rewriteCookie(c));
  const loc = h.get("Location");
  if (loc) h.set("Location", rewriteLocation(loc));
  denyCaching(h);
  return h;
}

// ── Forwarding ──────────────────────────────────────────────────────────────

const DROP_REQUEST_HEADERS = ["origin", "referer", "x-forwarded-for", "x-forwarded-proto", "x-real-ip", "host"];

/** Forwards one request to its upstream, streaming both bodies through. */
export async function forward(request: Request, host: string): Promise<Response> {
  const incoming = new URL(request.url);
  const target = new URL(incoming.pathname + incoming.search, host);
  const headers = new Headers();
  request.headers.forEach((value, key) => {
    const k = key.toLowerCase();
    // Cloudflare's own request headers describe the visitor, not us.
    if (DROP_REQUEST_HEADERS.includes(k) || k.startsWith("cf-")) return;
    headers.set(key, value);
  });
  const hasBody = request.method !== "GET" && request.method !== "HEAD";
  let upstream: Response;
  try {
    upstream = await fetch(target, {
      method: request.method,
      headers,
      body: hasBody ? request.body : undefined,
      // Redirects go back to the browser (with Location rewritten), as the Go
      // reverse proxy does; following here would hide them from the reader.
      redirect: "manual",
    });
  } catch (err) {
    console.error(JSON.stringify({ msg: "upstream error", path: incoming.pathname, error: String(err) }));
    return new Response("upstream unavailable", { status: 502 });
  }
  return new Response(upstream.body, {
    status: upstream.status,
    statusText: upstream.statusText,
    headers: rewriteResponseHeaders(upstream.headers),
  });
}

/** POST /store-logout: expires every store cookie (they are HttpOnly). */
export function logout(request: Request): Response {
  if (request.method !== "POST") {
    return new Response("use POST", { status: 405, headers: { Allow: "POST" } });
  }
  const h = new Headers();
  for (const name of STORE_COOKIES) {
    h.append(
      "Set-Cookie",
      `${name}=; Path=/; Max-Age=0; Expires=Thu, 01 Jan 1970 00:00:00 GMT; Secure; SameSite=None`,
    );
  }
  denyCaching(h);
  return new Response(null, { status: 204, headers: h });
}

// ── Batching ────────────────────────────────────────────────────────────────

/**
 * How many /api calls one batch may carry.
 *
 * Each item is one subrequest. Workers on the Free plan get 50 subrequests
 * per invocation and Paid plans more (see the Workers limits page); 24 stays
 * well inside Free with room to spare, and a download lane sends 8 at a time.
 */
export const BATCH_MAX = 24;

/**
 * How many upstream calls run at once within a batch. A Worker may hold only
 * six connections open at a time; more would just queue inside the runtime.
 */
export const BATCH_CONCURRENCY = 6;

/** The largest request body accepted, so a batch cannot exhaust memory. */
export const BATCH_BODY_LIMIT = 256 * 1024;

export type BatchItem = { status: number; body: string; error?: string };

/** Validates a batch request body; returns the list of form bodies or an error. */
export function parseBatch(raw: unknown): { requests: string[] } | { error: string } {
  if (typeof raw !== "object" || raw === null || !Array.isArray((raw as { requests?: unknown }).requests)) {
    return { error: 'expected {"requests": [string, ...]}' };
  }
  const requests = (raw as { requests: unknown[] }).requests;
  if (requests.length === 0) return { error: "no requests" };
  if (requests.length > BATCH_MAX) return { error: `at most ${BATCH_MAX} requests per batch` };
  if (!requests.every((r) => typeof r === "string")) return { error: "every request must be a form-encoded string" };
  return { requests: requests as string[] };
}

/** Runs [task] over [items] with at most [limit] in flight, keeping order. */
export async function mapLimited<T, R>(items: T[], limit: number, task: (item: T, i: number) => Promise<R>): Promise<R[]> {
  const out = new Array<R>(items.length);
  let next = 0;
  async function lane(): Promise<void> {
    while (next < items.length) {
      const i = next++;
      out[i] = await task(items[i], i);
    }
  }
  await Promise.all(Array.from({ length: Math.min(limit, items.length) }, lane));
  return out;
}

/**
 * POST /api/batch: several signed /api calls in one round trip.
 *
 * Each item is exactly the form body the client would have POSTed to /api/ —
 * already HMAC-signed with the device secret, which never reaches this
 * Worker. Items are forwarded in parallel (bounded), and answered in order; a
 * failed item is reported in its slot and does not fail the batch.
 */
export async function batch(request: Request, fetcher: typeof fetch = fetch): Promise<Response> {
  if (request.method !== "POST") {
    return new Response("use POST", { status: 405, headers: { Allow: "POST" } });
  }
  const declared = Number(request.headers.get("Content-Length") ?? "0");
  if (declared > BATCH_BODY_LIMIT) return json({ error: "batch too large" }, 413);
  let text: string;
  try {
    text = await request.text();
  } catch {
    return json({ error: "unreadable body" }, 400);
  }
  if (text.length > BATCH_BODY_LIMIT) return json({ error: "batch too large" }, 413);
  let raw: unknown;
  try {
    raw = JSON.parse(text);
  } catch {
    return json({ error: "body is not JSON" }, 400);
  }
  const parsed = parseBatch(raw);
  if ("error" in parsed) return json({ error: parsed.error }, 400);

  const responses = await mapLimited(parsed.requests, BATCH_CONCURRENCY, async (body): Promise<BatchItem> => {
    try {
      const r = await fetcher(`${APP_HOST}/api/`, {
        method: "POST",
        headers: { "Content-Type": "application/x-www-form-urlencoded" },
        body,
      });
      return { status: r.status, body: await r.text() };
    } catch (err) {
      return { status: 502, body: "", error: String(err) };
    }
  });
  return json({ responses }, 200);
}

function json(value: unknown, status: number): Response {
  const h = new Headers({ "Content-Type": "application/json; charset=utf-8" });
  denyCaching(h);
  return new Response(JSON.stringify(value), { status, headers: h });
}

// ── Entry point shared by the route files ───────────────────────────────────

export type Handler = (request: Request) => Promise<Response> | Response;

/**
 * Wraps a handler with the origin check and CORS, as ServeHTTP does in Go:
 * a disallowed origin is refused, a preflight answered, and an allowed
 * cross-origin response given its CORS headers.
 */
export async function guarded(request: Request, allowList: string, handler: Handler): Promise<Response> {
  const self = new URL(request.url).origin;
  const origin = request.headers.get("Origin");
  if (!originAllowed(origin, self, allowList)) {
    return new Response("origin not allowed", { status: 403, headers: { Vary: "Origin" } });
  }
  const cors = corsHeaders(request, self);
  if (request.method === "OPTIONS") {
    cors.append("Vary", "Origin");
    return new Response(null, { status: 204, headers: cors });
  }
  const response = await handler(request);
  const out = new Response(response.body, response);
  cors.forEach((v, k) => out.headers.set(k, v));
  out.headers.append("Vary", "Origin");
  return out;
}
