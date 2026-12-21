// POST /api/batch — several signed /api calls in one round trip. Takes
// precedence over the catch-all in [[path]].ts because it is more specific.
import { batch, guarded } from "../../src/proxy.ts";

export const onRequest: PagesFunction<Env> = (ctx) => guarded(ctx.request, ctx.env.ALLOWED_ORIGINS, (r) => batch(r));
