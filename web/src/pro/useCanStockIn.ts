import { useEffect, useState } from 'react'
import { getPurchaseRights } from '../data'
import { useMembership } from './membership'

/** May this member record a purchase? The server's answer; false while unknown, unreadable, or for a viewer. */
export function useCanStockIn(): boolean {
  const { membership } = useMembership()
  const pharmacyId = membership?.status === 'active' && membership.role !== 'viewer' ? membership.pharmacy_id : null
  const [answer, setAnswer] = useState<{ pharmacyId: string; can: boolean } | null>(null)
  useEffect(() => {
    if (!pharmacyId) return
    let active = true
    getPurchaseRights(pharmacyId)
      .then((r) => active && setAnswer({ pharmacyId, can: r.can_write }))
      .catch(() => undefined) // logged by the data layer: no button
    return () => {
      active = false
    }
  }, [pharmacyId])
  return pharmacyId !== null && answer?.pharmacyId === pharmacyId && answer.can
}
