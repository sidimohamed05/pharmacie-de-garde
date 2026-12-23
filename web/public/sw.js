// Dawaï service worker (website only; the Android app has its files inside the APK and no service worker).
// Its job: open the app without a connection. It keeps THE APP'S OWN FILES (HTML, JS, CSS, fonts, icons)
// and nothing else.
// SECURITY: only requests to this site's own origin are ever looked at. Supabase (REST, RPC, Auth,
// Realtime), map tiles and every other site are left to the browser, untouched and never stored.
// Citizen data for offline use lives in IndexedDB (web/src/data/offline/), not here.
//
// The build (vite.config.ts, plugin "dawai-sw") replaces the two values below: the list of files to
// keep and a version made from it. A new build = a new version = the old files are deleted.
const VERSION = 'dawai-shell-__DAWAI_VERSION__'
const PRECACHE = /* __DAWAI_PRECACHE__ */ ['/index.html', '/offline.html']
const SHELL = '/index.html'
const OFFLINE_PAGE = '/offline.html'
// Voice guidance (/audio/guide/…): kept once fetched, never deleted by a new app version (the files do not change).
const GUIDE_CACHE = 'dawai-guide-v1'
/** A weak connection that does not answer: the saved app opens after this. */
const NAVIGATION_TIMEOUT_MS = 4000

self.addEventListener('install', (event) => {
  event.waitUntil(
    caches
      .open(VERSION)
      .then((cache) => cache.addAll(PRECACHE.map((file) => new Request(file, { cache: 'reload' }))))
      // No skipWaiting here: a new version waits until the user taps « update » (UpdateBar), so it never
      // replaces the app in the middle of a sale or a form. The very first install activates by itself.
  )
})

self.addEventListener('message', (event) => {
  if (event.data?.type === 'SKIP_WAITING') self.skipWaiting()
})

self.addEventListener('activate', (event) => {
  event.waitUntil(
    caches
      .keys()
      .then((names) => Promise.all(names.filter((name) => name !== VERSION && name !== GUIDE_CACHE).map((name) => caches.delete(name))))
      .then(() => self.clients.claim()),
  )
})

function withTimeout(promise, ms) {
  return new Promise((resolve, reject) => {
    const timer = setTimeout(() => reject(new Error('timeout')), ms)
    promise.then(
      (value) => {
        clearTimeout(timer)
        resolve(value)
      },
      (error) => {
        clearTimeout(timer)
        reject(error)
      },
    )
  })
}

/** Pages: the network first (always the newest app); without it, the saved app, then the offline page. */
async function navigate(request) {
  try {
    return await withTimeout(fetch(request), NAVIGATION_TIMEOUT_MS)
  } catch {
    const cache = await caches.open(VERSION)
    return (await cache.match(SHELL)) ?? (await cache.match(OFFLINE_PAGE)) ?? Response.error()
  }
}

/** Built files (/assets/…, names with a hash: never change): the saved copy, else the network, then kept. */
async function asset(request) {
  const cache = await caches.open(VERSION)
  const saved = await cache.match(request)
  if (saved) return saved
  const response = await fetch(request)
  // Vercel answers a missing file with index.html (status 200): never keep that as a script.
  const html = (response.headers.get('content-type') ?? '').includes('text/html')
  if (response.ok && response.type === 'basic' && !html) await cache.put(request, response.clone())
  return response
}

/** Voice files: saved copy first, else the network, then kept (only real audio answers). */
async function guideFile(request) {
  const cache = await caches.open(GUIDE_CACHE)
  const saved = await cache.match(request)
  if (saved) return saved
  const response = await fetch(request)
  const audio = (response.headers.get('content-type') ?? '').startsWith('audio/')
  if (response.ok && response.status === 200 && response.type === 'basic' && audio) await cache.put(request, response.clone())
  return response
}

/** Other files of the list (icons, manifest, offline page): the network first, the saved copy without it. */
async function staticFile(request) {
  try {
    return await fetch(request)
  } catch {
    return (await caches.match(request, { cacheName: VERSION })) ?? Response.error()
  }
}

self.addEventListener('fetch', (event) => {
  const { request } = event
  if (request.method !== 'GET') return
  const url = new URL(request.url)
  // Another origin (Supabase, map tiles, Google…): not ours, never touched.
  if (url.origin !== self.location.origin) return
  if (request.mode === 'navigate') {
    event.respondWith(navigate(request))
    return
  }
  if (url.pathname.startsWith('/assets/')) {
    event.respondWith(asset(request))
    return
  }
  if (url.pathname.startsWith('/audio/guide/') && !request.headers.has('range')) {
    event.respondWith(guideFile(request))
    return
  }
  if (PRECACHE.includes(url.pathname)) event.respondWith(staticFile(request))
  // Everything else (face models, …): left to the browser.
})
