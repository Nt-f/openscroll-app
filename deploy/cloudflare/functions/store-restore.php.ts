// /store-restore.php -> app.artscroll.com (the account-link form and status)
import { APP_HOST, forward, guarded } from "../src/proxy.ts";

export const onRequest: PagesFunction<Env> = (ctx) => guarded(ctx.request, ctx.env.ALLOWED_ORIGINS, (r) => forward(r, APP_HOST));
