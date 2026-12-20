// Dawaï service worker. Its only job: show the "no connection" page when a page cannot be loaded.
// SECURITY: the cache holds the files listed below and nothing else. Nothing fetched while the app
// is used (Supabase answers, stock, reservations, sessions, map tiles, pages) is ever stored.
// Change VERSION when one of these files changes.
const VERSION = 'dawai-offline-v1'
const OFFLINE_PAGE = '/offline.html'
const FILES = [
  OFFLINE_PAGE,
  '/favicon.svg',
  '/offline/cairo-arabic-800.woff2',
  '/offline/cairo-latin-800.woff2',
  '/offline/plex-arabic-400.woff2',
  '/offline/plex-latin-400.woff2',
]

self.addEventListener('install', (event) => {
  event.waitUntil(
    caches
      .open(VERSION)
      .then((cache) => cache.addAll(FILES.map((file) => new Request(file, { cache: 'reload' }))))
      .then(() => self.skipWaiting()),
  )
})

self.addEventListener('activate', (event) => {
  event.waitUntil(
    caches
      .keys()
      .then((names) => Promise.all(names.filter((name) => name !== VERSION).map((name) => caches.delete(name))))
      .then(() => self.clients.claim()),
  )
})

self.addEventListener('fetch', (event) => {
  const { request } = event
  if (request.method !== 'GET') return
  // Pages: always the network; the offline page only when the network fails.
  if (request.mode === 'navigate') {
    event.respondWith(fetch(request).catch(async () => (await caches.match(OFFLINE_PAGE)) ?? Response.error()))
    return
  }
  // The offline page's own files. Everything else is left to the browser, untouched.
  const url = new URL(request.url)
  if (url.origin === self.location.origin && FILES.includes(url.pathname)) {
    event.respondWith(fetch(request).catch(async () => (await caches.match(url.pathname)) ?? Response.error()))
  }
})
