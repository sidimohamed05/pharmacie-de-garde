import { client, configError, fail } from '../client'
import { getPharmacies, getPharmacyStatuses } from '../pharmacies'
import { saveAllHours, type SavedHours } from './cache'
import { syncCatalog } from './catalog'
import { isOffline } from './network'
import { flushOutbox } from './outbox'
import { flushSales } from './sales'

/*
 * Silent background update of the local copy, each time a connection is there: at start, when the
 * connection comes back, when the app comes back to the screen (at most every MIN_GAP_MS).
 * getPharmacies / getPharmacyStatuses save their own answers; the catalog asks for changes only.
 */

const MIN_GAP_MS = 10 * 60 * 1000
const START_DELAY_MS = 3000 // after the first screen, not competing with it

let running: Promise<void> | null = null
let lastRun = 0

async function syncHours(): Promise<void> {
  const { data, error } = await client().rpc('offline_pharmacy_hours')
  if (error) fail('offline_pharmacy_hours', error)
  await saveAllHours((data as SavedHours[] | null) ?? [])
}

/** Updates everything now (one run at a time). Errors are logged, never shown. */
export function syncOfflineData(): Promise<void> {
  if (configError || isOffline()) return Promise.resolve()
  running ??= Promise.allSettled([syncCatalog(), getPharmacies(), getPharmacyStatuses(), syncHours()])
    .then((results) => {
      lastRun = Date.now()
      for (const r of results) if (r.status === 'rejected') console.warn('[offline] sync', r.reason)
    })
    .finally(() => {
      running = null
    })
  return running
}

let started = false

/** Starts the background updates (once, from main.tsx). */
export function startOfflineSync(): void {
  if (started || typeof window === 'undefined') return
  started = true
  const maybeSync = (force: boolean) => {
    if (force || Date.now() - lastRun >= MIN_GAP_MS) void syncOfflineData()
  }
  window.setTimeout(() => {
    maybeSync(true)
    void flushOutbox() // reservations saved without a connection
    void flushSales() // sales made without a connection (050)
  }, START_DELAY_MS)
  window.addEventListener('online', () => {
    void flushOutbox()
    void flushSales()
    maybeSync(true)
  })
  document.addEventListener('visibilitychange', () => {
    if (document.visibilityState !== 'visible') return
    maybeSync(false)
    void flushOutbox()
    void flushSales()
  })
}
