import { useEffect, useState } from 'react'
import { supabase } from '../lib/supabase'
import { fetchFaceStatus, fetchOpenShift, type FaceStatus, type OpenShift } from './presence'
import { LOW_STOCK_THRESHOLD } from './StockPanel'

/** Calls `load` now, then again (grouped) on each Realtime event, until unmounted. */
function useLive<T>(
  key: string | null,
  load: () => Promise<T>,
  subscribe: (channel: ReturnType<typeof supabase.channel>, reload: () => void) => void,
  pollMs?: number,
): T | undefined {
  const [value, setValue] = useState<T | undefined>(undefined)
  useEffect(() => {
    if (key === null) return
    let active = true
    let timer: ReturnType<typeof setTimeout> | undefined
    const apply = (v: T) => {
      if (active) setValue(v)
    }
    const reload = () => {
      clearTimeout(timer)
      timer = setTimeout(() => void load().then(apply), 300)
    }
    void load().then(apply)
    const channel = supabase.channel(`summary-${key}`)
    subscribe(channel, reload)
    channel.subscribe()
    const poll = pollMs ? setInterval(reload, pollMs) : undefined
    return () => {
      active = false
      clearTimeout(timer)
      clearInterval(poll)
      void supabase.removeChannel(channel)
    }
    // load / subscribe are rebuilt each render; `key` carries everything they depend on.
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [key, pollMs])
  return value
}

/**
 * People checked in right now (present_count, 011).
 * The owner receives every attendance event of the pharmacy. A worker only receives their own
 * (RLS), so for them the count also refreshes when the public status changes, and every 30 s.
 */
export function usePresentCount(pharmacyId: string, isOwner: boolean): number | null | undefined {
  return useLive(
    `present-${pharmacyId}`,
    async () => {
      const { data, error } = await supabase.rpc('present_count', { p_pharmacy_id: pharmacyId })
      if (error) {
        console.error('[present-count]', error)
        return null
      }
      return data as number
    },
    (channel, reload) => {
      channel
        .on('postgres_changes', { event: '*', schema: 'public', table: 'attendance', filter: `pharmacy_id=eq.${pharmacyId}` }, reload)
        .on('postgres_changes', { event: '*', schema: 'public', table: 'pharmacy_status', filter: `pharmacy_id=eq.${pharmacyId}` }, reload)
    },
    isOwner ? undefined : 30_000,
  )
}

export type StockAlerts = { low: number; out: number }

/** Owner: medicines at or below the low threshold, split into low (1..5) and out (0). */
export function useStockAlerts(pharmacyId: string, enabled: boolean): StockAlerts | null | undefined {
  return useLive(
    enabled ? `stock-alerts-${pharmacyId}` : null,
    async () => {
      const { data, error } = await supabase
        .from('inventory')
        .select('quantity')
        .eq('pharmacy_id', pharmacyId)
        .lte('quantity', LOW_STOCK_THRESHOLD)
      if (error) {
        console.error('[stock-alerts]', error)
        return null
      }
      const rows = (data as { quantity: number }[] | null) ?? []
      const out = rows.filter((r) => r.quantity <= 0).length
      return { low: rows.length - out, out }
    },
    (channel, reload) => {
      channel.on('postgres_changes', { event: '*', schema: 'public', table: 'inventory', filter: `pharmacy_id=eq.${pharmacyId}` }, reload)
    },
  )
}

export type MyPresence = { shift: OpenShift; face: FaceStatus | null }

/** The signed-in member's open shift and face status, live on their own attendance rows. */
export function useMyPresence(pharmacyId: string, userId: string | undefined): MyPresence | undefined {
  const value = useLive(
    userId ? `me-${pharmacyId}-${userId}` : null,
    async () => {
      const [shift, face] = await Promise.all([fetchOpenShift(pharmacyId, userId!), fetchFaceStatus()])
      return shift === undefined ? undefined : { shift, face }
    },
    (channel, reload) => {
      channel.on('postgres_changes', { event: '*', schema: 'public', table: 'attendance', filter: `user_id=eq.${userId}` }, reload)
    },
  )
  return value ?? undefined
}
