import { useEffect, useState } from 'react'
import { getPharmacies, getPharmacyStatuses, subscribePharmacyStatuses, type Pharmacy, type PharmacyStatus } from '../data'

type Result = {
  pharmacies: Pharmacy[] | null
  statuses: Map<string, PharmacyStatus>
  error: boolean
}

/** Every pharmacy and its status, the status kept live (Realtime). */
export function useLivePharmacies(): Result {
  const [pharmacies, setPharmacies] = useState<Pharmacy[] | null>(null)
  const [statuses, setStatuses] = useState<Map<string, PharmacyStatus>>(new Map())
  const [error, setError] = useState(false)

  useEffect(() => {
    let active = true
    let unsubscribe = () => {}
    try {
      // Subscribe first, so no change is lost between the read and the subscription.
      unsubscribe = subscribePharmacyStatuses((row) => {
        if (active) setStatuses((prev) => new Map(prev).set(row.pharmacy_id, row))
      })
    } catch {
      // Not configured: the read below fails too and reports the error.
    }
    Promise.all([getPharmacies(), getPharmacyStatuses()])
      .then(([list, rows]) => {
        if (!active) return
        setPharmacies(list)
        setStatuses((live) => {
          const next = new Map(rows.map((s) => [s.pharmacy_id, s]))
          // A Realtime update newer than the read wins.
          for (const [id, s] of live) if (s.updated_at >= (next.get(id)?.updated_at ?? '')) next.set(id, s)
          return next
        })
      })
      .catch(() => active && setError(true))
    return () => {
      active = false
      unsubscribe()
    }
  }, [])

  return { pharmacies, statuses, error }
}
