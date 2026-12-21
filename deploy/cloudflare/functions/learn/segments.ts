// POST /learn/segments — Learn mode's word-by-word analysis, shared cache in
// KV. See src/learn/segments.ts.
import { guarded } from "../../src/proxy.ts";
import { learnSegments, modelConfig } from "../../src/learn/segments.ts";
import { limiterFor } from "../../src/learn/ratelimit.ts";

export const onRequest: PagesFunction<Env & LearnEnv> = (ctx) =>
  guarded(ctx.request, ctx.env.ALLOWED_ORIGINS, (r) =>
    learnSegments(r, {
      run: ctx.env.AI ? (model, inputs) => ctx.env.AI!.run(model, inputs) : null,
      config: modelConfig(ctx.env),
      cache: ctx.env.LEARN_CACHE ?? null,
      limitAnalyse: limiterFor("analyse", ctx.env.LEARN_LIMITER),
      limitAny: limiterFor("any"),
    }),
  );
