import { isNativeApp } from './native'

/**
 * App files kept for use without a connection (public/sw.js, never data). Production site only: in dev it would get in the way of Vite's reloads,
 * and the Android app has its files on the phone (no service worker there).
 */
export function registerServiceWorker(): void {
  if (isNativeApp || !import.meta.env.PROD || !('serviceWorker' in navigator)) return
  window.addEventListener('load', () => {
    navigator.serviceWorker.register('/sw.js').catch((error: unknown) => console.warn('[sw]', error))
  })
}
