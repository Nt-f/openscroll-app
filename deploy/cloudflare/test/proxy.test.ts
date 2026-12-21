// Unit tests for the parts of the proxy that do not need the Workers runtime.
// Mirrors proxy/*_test.go so the two implementations stay in step.
import { test } from "node:test";
import assert from "node:assert/strict";
import {
  BATCH_MAX,
  batch,
  logout,
  mapLimited,
  originAllowed,
  parseBatch,
  rewriteCookie,
  rewriteLocation,
  rewriteResponseHeaders,
  upstreamFor,
} from "../src/proxy.ts";

test("routing: longest prefix wins", () => {
  assert.equal(upstreamFor("/api/"), "https://app.artscroll.com");
  assert.equal(upstreamFor("/store-restore.php"), "https://app.artscroll.com");
  assert.equal(upstreamFor("/store/account/link"), "https://inappstore.artscroll.com");
  assert.equal(upstreamFor("/library"), "");
});

test("location: own hosts reduced to a path, others left alone", () => {
  assert.equal(rewriteLocation("https://inappstore.artscroll.com/store/account/link?x=1"), "/store/account/link?x=1");
  assert.equal(rewriteLocation("https://app.artscroll.com/store-restore.php"), "/store-restore.php");
  // Path the proxy would send to a *different* host: keep absolute.
  assert.equal(rewriteLocation("https://app.artscroll.com/store/account"), "https://app.artscroll.com/store/account");
  assert.equal(rewriteLocation("https://accounts.example.com/login"), "https://accounts.example.com/login");
  assert.equal(rewriteLocation("/already/relative"), "/already/relative");
});

test("cookies: host-only, SameSite=None, Secure", () => {
  const c = rewriteCookie("XSRF-TOKEN=abc; Domain=.artscroll.com; Path=/; SameSite=Lax");
  assert.equal(c, "XSRF-TOKEN=abc; Path=/; SameSite=None; Secure");
  assert.equal(rewriteCookie("a=b; Secure"), "a=b; Secure; SameSite=None");
});

test("response headers: no upstream CORS, no caching, cookies rewritten", () => {
  const up = new Headers();
  up.set("Access-Control-Allow-Origin", "https://app.artscroll.com");
  up.set("Expires", "tomorrow");
  up.append("Set-Cookie", "a=1; Domain=x.com");
  up.append("Set-Cookie", "b=2; SameSite=Strict; Secure");
  const h = rewriteResponseHeaders(up);
  assert.equal(h.get("Access-Control-Allow-Origin"), null);
  assert.equal(h.get("Expires"), null);
  assert.equal(h.get("Cache-Control"), "no-store");
  assert.deepEqual(h.getSetCookie(), ["a=1; SameSite=None; Secure", "b=2; Secure; SameSite=None"]);
});

test("origins: same-origin always, others only when listed", () => {
  const self = "https://reader.example.com";
  assert.ok(originAllowed(null, self, ""));
  assert.ok(originAllowed(self, self, ""));
  assert.ok(!originAllowed("https://evil.example", self, ""));
  assert.ok(originAllowed("http://localhost:5173", self, "http://localhost:5173/, https://x.com"));
  assert.ok(originAllowed("https://any.example", self, "*"));
});

test("logout: POST only, expires the three store cookies", () => {
  assert.equal(logout(new Request("https://r/store-logout")).status, 405);
  const r = logout(new Request("https://r/store-logout", { method: "POST" }));
  assert.equal(r.status, 204);
  const names = r.headers.getSetCookie().map((c) => c.split("=")[0]);
  assert.deepEqual(names, ["artscroll-session", "XSRF-TOKEN", "device_token"]);
});

test("batch: validation", () => {
  assert.ok("error" in parseBatch({}));
  assert.ok("error" in parseBatch({ requests: [] }));
  assert.ok("error" in parseBatch({ requests: [1] }));
  assert.ok("error" in parseBatch({ requests: Array(BATCH_MAX + 1).fill("a=1") }));
  assert.deepEqual(parseBatch({ requests: ["a=1"] }), { requests: ["a=1"] });
});

test("mapLimited keeps order and bounds concurrency", async () => {
  let live = 0;
  let peak = 0;
  const out = await mapLimited([5, 1, 4, 2, 3, 0, 6, 7], 3, async (n) => {
    live++;
    peak = Math.max(peak, live);
    await new Promise((r) => setTimeout(r, n));
    live--;
    return n * 10;
  });
  assert.deepEqual(out, [50, 10, 40, 20, 30, 0, 60, 70]);
  assert.ok(peak <= 3);
});

test("batch: forwards each body to /api/, answers in order, isolates failures", async () => {
  const seen: string[] = [];
  const fake = (async (url: string | URL | Request, init?: RequestInit) => {
    assert.equal(String(url), "https://app.artscroll.com/api/");
    const body = String(init?.body);
    seen.push(body);
    if (body === "boom=1") throw new Error("network");
    await new Promise((r) => setTimeout(r, body === "slow=1" ? 20 : 1));
    return new Response(`echo:${body}`, { status: 200 });
  }) as typeof fetch;
  const req = new Request("https://r/api/batch", {
    method: "POST",
    body: JSON.stringify({ requests: ["slow=1", "boom=1", "fast=1"] }),
  });
  const res = await batch(req, fake);
  assert.equal(res.status, 200);
  assert.equal(res.headers.get("Cache-Control"), "no-store");
  const { responses } = (await res.json()) as { responses: { status: number; body: string; error?: string }[] };
  assert.deepEqual(responses.map((r) => r.body), ["echo:slow=1", "", "echo:fast=1"]);
  assert.equal(responses[1].status, 502);
  assert.equal(seen.length, 3);
});

test("batch: rejects GET and bad JSON", async () => {
  assert.equal((await batch(new Request("https://r/api/batch"))).status, 405);
  assert.equal((await batch(new Request("https://r/api/batch", { method: "POST", body: "nope" }))).status, 400);
});
