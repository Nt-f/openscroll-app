// GET /kindle/latest.json and /kindle/<package>: Kindle releases (src/kindle/releases.ts).
import { serveRelease } from "../../src/kindle/releases.ts";

interface KindleEnv {
  KINDLE_RELEASES?: KVNamespace;
}

export const onRequestGet: PagesFunction<KindleEnv> = (ctx) => serveRelease(new URL(ctx.request.url).pathname, ctx.env.KINDLE_RELEASES);
