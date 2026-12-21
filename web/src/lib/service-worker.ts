import { isNativeApp } from './native'

/**
 * App files kept for use without a connection (public/sw.js, never data). Production site only: in dev it would get in the way of Vite's reloads,
 * and the Android app has its files on the phone (no service worker there).
 */
export function registerServiceWorker(): void {
  if (isNativeApp || !import.meta.env.PROD || !('serviceWorker' in navigator)) return
  window.addEventListener('load', () => {
    navigator.serviceWorker
      .register('/sw.js', { updateViaCache: 'none' })
      .then((registration) => {
        // The browser looks for a new sw.js when a page is opened. A pharmacist keeps the app open for days:
        // look again when the tab comes back to the front, at most once an hour. Its version changes with
        // every build (vite.config.ts), the new one takes over by itself (skipWaiting + clients.claim).
        let checkedAt = Date.now()
        document.addEventListener('visibilitychange', () => {
          if (document.visibilityState !== 'visible' || Date.now() - checkedAt < 60 * 60 * 1000) return
          checkedAt = Date.now()
          registration.update().catch(() => undefined) // offline: next time
        })
      })
      .catch((error: unknown) => console.warn('[sw]', error))
  })
}
