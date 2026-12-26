import { useEffect, useState } from 'react'
import { getSaleSettings } from '../../data'

/** A worker sees the customers only if the owner lets him sell on credit. */
export function useMayCredit(pharmacyId: string, worker: boolean): boolean {
  const [may, setMay] = useState(false)
  useEffect(() => {
    if (!worker) return
    let live = true
    getSaleSettings(pharmacyId)
      .then((s) => live && setMay(!!s.worker_can_credit))
      .catch(() => undefined)
    return () => {
      live = false
    }
  }, [pharmacyId, worker])
  return worker && may
}
