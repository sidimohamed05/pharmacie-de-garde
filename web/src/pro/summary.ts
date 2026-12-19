import { getFaceStatus, getOpenShift, getPresentCount, getStockAlertCounts, subscribeMyAttendance, subscribePharmacyAttendance, subscribePharmacyStatus, subscribeStock, type FaceStatus, type OpenShift } from '../data'
import { useLiveQuery } from '../hooks/useLiveQuery'
import { LOW_STOCK_THRESHOLD } from './stockLevels'

/**
 * People checked in right now (present_count, 016).
 * The owner receives every attendance event of the pharmacy. A worker only receives their own
 * (RLS), so for them the count also refreshes when the public status changes, and every 30 s.
 * undefined = loading, null = could not load.
 */
export function usePresentCount(pharmacyId: string): number | null | undefined {
  const q = useLiveQuery(
    `present-${pharmacyId}`,
    () => getPresentCount(pharmacyId),
    (cb) => {
      const a = subscribePharmacyAttendance(pharmacyId, cb)
      const b = subscribePharmacyStatus(pharmacyId, cb)
      const poll = window.setInterval(cb, 30_000)
      return () => {
        a()
        b()
        window.clearInterval(poll)
      }
    },
  )
  return q.state === 'ok' ? q.data : q.state === 'error' ? null : undefined
}

export type StockAlerts = { low: number; out: number }

/** Medicines at or below the low threshold, split into low (1..5) and out (0). */
export function useStockAlerts(pharmacyId: string): StockAlerts | null | undefined {
  const q = useLiveQuery(`stock-alerts-${pharmacyId}`, () => getStockAlertCounts(pharmacyId, LOW_STOCK_THRESHOLD), (cb) => subscribeStock(pharmacyId, cb))
  return q.state === 'ok' ? q.data : q.state === 'error' ? null : undefined
}

export type MyPresence = { shift: OpenShift; face: FaceStatus | null }

/** The signed-in member's open shift and face status, live on their own attendance rows. */
export function useMyPresence(pharmacyId: string, userId: string | undefined): MyPresence | undefined {
  const q = useLiveQuery(
    userId ? `me-${pharmacyId}-${userId}` : null,
    async () => {
      const [shift, face] = await Promise.all([getOpenShift(pharmacyId, userId!), getFaceStatus().catch(() => null)])
      return { shift, face }
    },
    (cb) => subscribeMyAttendance(userId!, cb),
  )
  return q.state === 'ok' ? q.data : undefined
}
