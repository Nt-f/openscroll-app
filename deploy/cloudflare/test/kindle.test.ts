import { test } from "node:test";
import assert from "node:assert/strict";
import { serveRelease, type KvLike } from "../src/kindle/releases.ts";

function kv(entries: Record<string, string>): KvLike {
  return {
    async get(key: string, type: "text" | "stream") {
      const v = entries[key];
      if (v === undefined) return null;
      return type === "text" ? v : new Response(v).body;
    },
  } as KvLike;
}

test("the manifest and a published package are served; nothing else is looked up", async () => {
  const store = kv({ "latest.json": '{"build":7}', "pkg:openscroll_0.3.0_b7_kindlehf.kpkg": "PKG" });
  const m = await serveRelease("/kindle/latest.json", store);
  assert.equal(m.status, 200);
  assert.equal(m.headers.get("cache-control"), "no-cache");
  assert.deepEqual(await m.json(), { build: 7 });
  const p = await serveRelease("/kindle/openscroll_0.3.0_b7_kindlehf.kpkg", store);
  assert.equal(p.status, 200);
  assert.equal(await p.text(), "PKG");
  assert.match(p.headers.get("cache-control") ?? "", /immutable/);
  for (const bad of ["/kindle/latest.json/../x", "/kindle/pkg:openscroll_0.3.0_b7_kindlehf.kpkg", "/kindle/../learn", "/kindle/openscroll_0.3.0_b8_kindlehf.kpkg"]) {
    assert.equal((await serveRelease(bad, store)).status, 404, bad);
  }
});

test("without the namespace, or before a first release, it says so", async () => {
  assert.equal((await serveRelease("/kindle/latest.json", undefined)).status, 503);
  assert.equal((await serveRelease("/kindle/latest.json", kv({}))).status, 404);
});
