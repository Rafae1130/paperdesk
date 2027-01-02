// Keeps every file of the app on the device. tool/build_web.sh fills in the version and the list of files with their sizes.
const VERSION = '@VERSION@', FILES = [/*FILES*/];
const name = 'app-' + VERSION;

self.addEventListener('install', (e) => {
  e.waitUntil(getAll());
});

// Fetches the files, the largest first, and tells the windows that are open how far it is (new_version_web.dart).
async function getAll() {
  const c = await caches.open(name), todo = FILES.toSorted((a, b) => b[1] - a[1]), size = todo.reduce((n, f) => n + f[1], 0);
  let got = 0, told = 0;
  const tell = async () => {
    if (Date.now() - told < 100 && got < size) return;
    told = Date.now();
    for (const w of await self.clients.matchAll({ type: 'window', includeUncontrolled: true })) w.postMessage({ part: got / size, size });
  };
  const get = async ([file]) => {
    const res = await fetch(new Request(file, { cache: 'reload' }));
    if (!res.ok) throw new Error(`${file}: ${res.status}`);
    // Safari does not keep an answer that is still coming in, so it is put together first.
    const parts = [];
    for (let from = res.body.getReader(), piece; !(piece = await from.read()).done;) {
      parts.push(piece.value);
      got += piece.value.length;
      tell();
    }
    const headers = new Headers(res.headers);
    for (const h of ['content-encoding', 'content-length']) headers.delete(h); // of the packed file
    await c.put(file, new Response(new Blob(parts), { headers }));
  };
  const some = async () => { while (todo.length) await get(todo.shift()); };
  await Promise.all([some(), some(), some(), some(), some(), some()]);
}

// The user does not want to wait until the app is opened the next time.
self.addEventListener('message', (e) => { if (e.data === 'start') self.skipWaiting(); });

// Runs once no window uses the old version any more. The PDFs are in a cache of their own and stay.
self.addEventListener('activate', (e) => {
  e.waitUntil((async () => {
    for (const k of await caches.keys()) if (k.startsWith('app-') && k !== name) await caches.delete(k);
    await self.clients.claim();
  })());
});

// What turns speech into text is large, and only for those who talk with the AI: it is kept from the first time on, for all versions.
const speech = 'speech-1';
async function spoken(request) {
  const c = await caches.open(speech), kept = await c.match(request);
  if (kept) return kept;
  const res = await fetch(request);
  // Without room for it, it is fetched again the next time.
  if (res.status === 200) c.put(request, res.clone()).catch(() => {});
  return res;
}

self.addEventListener('fetch', (e) => {
  const url = new URL(e.request.url);
  // The sign-in helper (_worker.js) must always be asked itself.
  if (e.request.method !== 'GET' || url.origin !== location.origin || url.pathname.startsWith('/api/')) return;
  if (url.pathname.includes('/speech/model/')) return e.respondWith(spoken(e.request));
  e.respondWith((async () => {
    const c = await caches.open(name);
    return (await c.match(e.request, { ignoreSearch: true })) ?? fetch(e.request);
  })());
});
