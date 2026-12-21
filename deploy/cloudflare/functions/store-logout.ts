// POST /store-logout — expires the HttpOnly store cookies, which the reader
// cannot clear itself. Ours, not ArtScroll's.
import { guarded, logout } from "../src/proxy.ts";

export const onRequest: PagesFunction<Env> = (ctx) => guarded(ctx.request, ctx.env.ALLOWED_ORIGINS, (r) => logout(r));
