// POST /learn/progress — Learn progress synced across a reader's devices,
// keyed by an anonymous id for their ArtScroll account. See src/learn/progress.ts.
import { guarded } from "../../src/proxy.ts";
import { learnProgress } from "../../src/learn/progress.ts";
import { limiterFor } from "../../src/learn/ratelimit.ts";

export const onRequest: PagesFunction<Env & LearnEnv> = (ctx) =>
  guarded(ctx.request, ctx.env.ALLOWED_ORIGINS, (r) =>
    learnProgress(r, {
      db: ctx.env.LEARN_DB ?? null,
      secret: ctx.env.LEARN_ID_SECRET ?? "",
      cache: ctx.env.LEARN_CACHE ?? null,
      limitAccount: limiterFor("account"),
      limitAny: limiterFor("any"),
    }),
  );
