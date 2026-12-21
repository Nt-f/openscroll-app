// The worker at the site's root, for devices that met the site before the
// app moved under /app/.
//
// The site was first the SvelteKit reader, served from "/" with its worker
// at /service-worker.js; then the Flutter app, served from "/" for a while
// with Flutter's worker at /flutter_service_worker.js; then the landing page
// at "/" and the app under /app/ with a worker of its own. Both old workers
// had scope "/", and both their paths then answered with the landing page's
// HTML, which a browser refuses as an update: so those devices kept the old
// worker for good, and the home-screen icon the SvelteKit reader installed
// (start_url /library) still opened through it. Offline, it answered from
// a cache the new app's worker had since deleted (both used the prefix
// "openscroll-"), or with the old reader.
//
// Both paths now serve this file (the deploy copies it to
// flutter_service_worker.js), so whichever old worker a device has is
// replaced by it at its next update check. It:
//   - forwards a navigation to an old app route (/library, /viewer, …) to
//     the app under /app/, online or off: the app's own worker then serves
//     it offline. An old icon opens the app;
//   - keeps the landing page readable offline;
//   - deletes the old workers' caches, and never touches the app's.
// The app's own pages are not this worker's: /app/ has a better-matching
// registration, so the browser asks that one.
const ROOT_CACHE = 'os-root-v1';

// The SvelteKit reader's routes, and where each now lives in the app (hash
// routes). Anything else outside /app/ that is not the landing page goes to
// the app's home.
const ROUTES = [
  ['/library', '/app/#/library'],
  ['/downloads', '/app/#/downloads'],
];

self.addEventListener('install', (event) => {
  self.skipWaiting();
  event.waitUntil(caches.open(ROOT_CACHE).then((c) => c.add(new Request('/', { cache: 'no-cache' }))).catch(() => {}));
});

self.addEventListener('activate', (event) => {
  event.waitUntil((async () => {
    for (const key of await caches.keys()) {
      // Flutter's worker's caches, and the SvelteKit reader's (named for its
      // build time, "openscroll-" and 13 digits). The app's are "openscroll-"
      // and 16 hex digits, and are left alone.
      if (key.startsWith('flutter-') || /^openscroll-\d{13}$/.test(key)) await caches.delete(key);
    }
    await self.clients.claim();
  })());
});

self.addEventListener('fetch', (event) => {
  const req = event.request;
  if (req.mode !== 'navigate' || req.method !== 'GET') return;
  const url = new URL(req.url);
  if (url.origin !== location.origin || url.pathname.startsWith('/app/')) return;
  if (url.pathname === '/' || url.pathname === '/index.html') {
    // The landing page: fresh when online, the kept copy when not.
    event.respondWith((async () => {
      try {
        const res = await fetch(req);
        if (res.ok) (await caches.open(ROOT_CACHE)).put('/', res.clone());
        return res;
      } catch (error) {
        const kept = await caches.match('/', { cacheName: ROOT_CACHE });
        if (kept) return kept;
        throw error;
      }
    })());
    return;
  }
  const to = ROUTES.find(([from]) => url.pathname === from || url.pathname.startsWith(from + '/'))?.[1] ?? '/app/';
  event.respondWith(Response.redirect(new URL(to, location.origin).href, 302));
});
