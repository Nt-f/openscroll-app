// /store/* -> inappstore.artscroll.com (the in-app store's account pages)
import { STORE_HOST, forward, guarded } from "../../src/proxy.ts";

export const onRequest: PagesFunction<Env> = (ctx) => guarded(ctx.request, ctx.env.ALLOWED_ORIGINS, (r) => forward(r, STORE_HOST));
