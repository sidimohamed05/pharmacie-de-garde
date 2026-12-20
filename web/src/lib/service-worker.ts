/** Offline page (public/sw.js). Production only: in dev it would get in the way of Vite's reloads. */
export function registerServiceWorker(): void {
  if (!import.meta.env.PROD || !('serviceWorker' in navigator)) return
  window.addEventListener('load', () => {
    navigator.serviceWorker.register('/sw.js').catch((error: unknown) => console.warn('[sw]', error))
  })
}
