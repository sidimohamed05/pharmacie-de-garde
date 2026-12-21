import { useEffect, useState } from 'react'
import { getPendingReservations, subscribeOutbox, type PendingReservation } from '../data'

/** The requests saved on this phone without a connection, kept in step with the outbox. */
export function usePendingReservations(): PendingReservation[] | null {
  const [list, setList] = useState<PendingReservation[] | null>(null)
  useEffect(() => {
    let active = true
    const load = () => void getPendingReservations().then((l) => active && setList(l))
    load()
    const stop = subscribeOutbox(load)
    return () => {
      active = false
      stop()
    }
  }, [])
  return list
}
