// Offline copy of public citizen data (v2.19, 028). Used by the data layer only, plus these exports.
import { pharmaciesSavedAt } from './cache'
import { catalogSavedAt } from './catalog'

export { startOfflineSync, syncOfflineData } from './sync'
export {
  confirmPendingReservation,
  discardPendingReservation,
  flushOutbox,
  getPendingReservations,
  needsConfirmation,
  PENDING_CONFIRM_AFTER_MS,
  reserveOrQueue,
  sentReservation,
  subscribeOutbox,
  type PendingReservation,
} from './outbox'
export {
  discardSale,
  flushSales,
  getPendingSales,
  getSellData,
  retrySale,
  sellOrQueue,
  subscribeSales,
  type PendingSale,
  type SellData,
} from './sales'
export { isOffline, isUsingSavedData, subscribeUsingSavedData } from './network'

/** When the local copy was last updated (ms), per part; null = never saved on this phone. */
export async function getOfflineSavedAt(): Promise<{ catalog: number | null; pharmacies: number | null }> {
  const [catalog, pharmacies] = await Promise.all([catalogSavedAt(), pharmaciesSavedAt()])
  return { catalog, pharmacies }
}
