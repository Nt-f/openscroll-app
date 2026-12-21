// /together/* -> the learn-together Worker (../../together), over a service
// binding: a Durable Object cannot live in a Pages project. The binding call
// is not billed as a second request. Without the binding (a deployment that
// has not set it up) the feature answers 404 and the app says it is
// unavailable.
export const onRequest: PagesFunction<Env> = (ctx) => {
  const together = ctx.env.TOGETHER as Fetcher | undefined;
  if (!together) return Response.json({ error: "learn together is not set up here" }, { status: 404, headers: { "Cache-Control": "no-store" } });
  return together.fetch(ctx.request);
};
