export const onRequest: PagesFunction = () => new Response("ok\n", { headers: { "Content-Type": "text/plain; charset=utf-8" } });
