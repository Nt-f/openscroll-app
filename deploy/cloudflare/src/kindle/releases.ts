// Kindle releases: /kindle/latest.json and the packages it names, served from
// the KINDLE_RELEASES KV namespace (app/kindle/publish.sh writes them).
//
// Not static files: a web deploy replaces the whole site with whatever is in
// ./public at that moment, from whichever checkout runs it, and the Kindle
// packages are built elsewhere and too big for git. Kept in KV they survive
// every web deploy, and a release is published without one.
//
// What is served is only ever what was published: the manifest as written,
// and a package by its exact name. The Kindle checks each package's SHA-256
// and the release key's signature (app/lib/eink/kindle_update.dart), so this
// endpoint is trusted for availability only.

export interface KvLike {
  get(key: string, type: "text"): Promise<string | null>;
  get(key: string, type: "stream"): Promise<ReadableStream | null>;
}

/** A package name as publish.sh writes it. Anything else is not looked up. */
const PACKAGE = /^openscroll_[0-9][0-9.]*_b[0-9]+_kindlehf\.kpkg$/;

export async function serveRelease(path: string, kv: KvLike | undefined): Promise<Response> {
  if (!kv) return text(503, "Kindle releases are not configured here.");
  const name = path.replace(/^\/?kindle\/?/, "");
  if (name === "latest.json") {
    const manifest = await kv.get("latest.json", "text");
    if (manifest === null) return text(404, "No Kindle release has been published.");
    return new Response(manifest, {
      headers: { "content-type": "application/json; charset=utf-8", "cache-control": "no-cache" },
    });
  }
  if (!PACKAGE.test(name)) return text(404, "Not found.");
  const body = await kv.get(`pkg:${name}`, "stream");
  if (body === null) return text(404, "Not found.");
  return new Response(body, {
    headers: {
      "content-type": "application/gzip",
      // A package's name carries its build number: it never changes.
      "cache-control": "public, max-age=31536000, immutable",
    },
  });
}

function text(status: number, body: string): Response {
  return new Response(body + "\n", { status, headers: { "content-type": "text/plain; charset=utf-8", "cache-control": "no-store" } });
}
