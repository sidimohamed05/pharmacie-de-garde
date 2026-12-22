import { useSyncExternalStore } from 'react'
import { isNativeApp } from './native'

const CHECK_EVERY_MS = 30 * 60 * 1000
/** Coming back to the app: look again, but not more than once a minute. */
const MIN_GAP_MS = 60 * 1000

let waiting: ServiceWorker | null = null
let reloading = false
const listeners = new Set<() => void>()

function setWaiting(worker: ServiceWorker | null): void {
  waiting = worker
  listeners.forEach((listener) => listener())
}

/** True when a new version of the app is downloaded and waits for the user's « update » (website only). */
export function useUpdateReady(): boolean {
  return useSyncExternalStore(
    (listener) => {
      listeners.add(listener)
      return () => void listeners.delete(listener)
    },
    () => waiting !== null,
    () => false,
  )
}

/** Activates the waiting version; the page reloads once it has taken over. Never called by itself. */
export function applyUpdate(): void {
  if (!waiting) return
  reloading = true
  waiting.postMessage({ type: 'SKIP_WAITING' })
}

/**
 * App files kept for use without a connection (public/sw.js, never data). Production site only: in dev it would get in the way of Vite's reloads,
 * and the Android app has its files on the phone (no service worker there).
 * A new version is never applied by itself (the pharmacist may be selling or filling a form): it waits for the « update » button.
 */
export function registerServiceWorker(): void {
  if (isNativeApp || !import.meta.env.PROD || !('serviceWorker' in navigator)) return
  const container = navigator.serviceWorker
  // The new version has taken over after the button: show it.
  container.addEventListener('controllerchange', () => {
    if (reloading) window.location.reload()
  })
  window.addEventListener('load', () => {
    container
      .register('/sw.js', { updateViaCache: 'none' })
      .then((registration) => {
        const watch = (worker: ServiceWorker | null) => {
          if (!worker) return
          worker.addEventListener('statechange', () => {
            // `controller` is empty on the very first visit: nothing old to replace, no bar.
            if (worker.state === 'installed' && container.controller) setWaiting(worker)
          })
        }
        if (registration.waiting && container.controller) setWaiting(registration.waiting)
        watch(registration.installing)
        registration.addEventListener('updatefound', () => watch(registration.installing))

        // The browser looks for a new sw.js when a page is opened; a pharmacist keeps the app open for days:
        // look again when the tab comes back to the front and every 30 minutes.
        let checkedAt = Date.now()
        const check = () => {
          checkedAt = Date.now()
          registration.update().catch(() => undefined) // offline: next time
        }
        document.addEventListener('visibilitychange', () => {
          if (document.visibilityState === 'visible' && Date.now() - checkedAt >= MIN_GAP_MS) check()
        })
        window.setInterval(check, CHECK_EVERY_MS)
      })
      .catch((error: unknown) => console.warn('[sw]', error))
  })
}
