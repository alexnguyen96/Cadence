// Lets Cadence start without a connection.
//
// What the server has is always asked for first, so that a new version is seen
// at once; the last answer is kept for when there is none. Only Cadence's own
// files are kept here: books and episodes are the app's business.
// The name is from when the app was called Canto; what is kept stays in use.
const NAME = 'canto-shell';

self.addEventListener('install', () => self.skipWaiting());
self.addEventListener('activate', (e) => e.waitUntil(self.clients.claim()));

const late = (ms) => new Promise((_, fail) => setTimeout(() => fail(Error('late')), ms));

async function answer(request) {
  const cache = await caches.open(NAME);
  const known = await cache.match(request, { ignoreVary: true });
  const asked = fetch(request).then(async (r) => {
    if (r.ok && r.status === 200) await cache.put(request, r.clone());
    return r;
  });
  if (!known) return asked;
  // A slow connection does not hold up what is here already.
  asked.catch(() => {});
  return Promise.race([asked, late(4000)]).catch(() => known);
}

function isOurs(address) {
  const url = new URL(address), home = new URL(self.registration.scope);
  if (url.origin !== home.origin || !url.pathname.startsWith(home.pathname)) return false;
  const path = url.pathname.slice(home.pathname.length);
  // The way through to other servers, see server/.
  return !path.startsWith('through/') && path !== 'cadence.json';
}

self.addEventListener('fetch', (e) => {
  if (e.request.method !== 'GET' || e.request.headers.has('range')) return;
  if (isOurs(e.request.url)) e.respondWith(answer(e.request));
});

self.addEventListener('message', (e) => e.waitUntil((async () => {
  const cache = await caches.open(NAME);
  for (const url of new Set(e.data)) {
    if (isOurs(url) && !await cache.match(url, { ignoreVary: true })) {
      await cache.add(url).catch(() => {});
    }
  }
})()));
