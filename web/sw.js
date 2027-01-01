// Keeps every file of the app on the device. tool/build_web.sh fills in the version and the list of files.
const VERSION = '@VERSION@', FILES = [/*FILES*/];
const name = 'app-' + VERSION;

self.addEventListener('install', (e) => {
  e.waitUntil(caches.open(name).then((c) => c.addAll(FILES.map((f) => new Request(f, { cache: 'reload' })))));
});

// Runs once no window uses the old version any more. The PDFs are in a cache of their own and stay.
self.addEventListener('activate', (e) => {
  e.waitUntil((async () => {
    for (const k of await caches.keys()) if (k.startsWith('app-') && k !== name) await caches.delete(k);
    await self.clients.claim();
  })());
});

self.addEventListener('fetch', (e) => {
  const url = new URL(e.request.url);
  // The sign-in helper (_worker.js) must always be asked itself.
  if (e.request.method !== 'GET' || url.origin !== location.origin || url.pathname.startsWith('/api/')) return;
  e.respondWith((async () => {
    const c = await caches.open(name);
    return (await c.match(e.request, { ignoreSearch: true })) ?? fetch(e.request);
  })());
});
