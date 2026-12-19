import { useEffect, useRef, useState } from 'react'
import { getPharmacyReservations, reservationStatusAt, subscribePharmacyReservations, type Reservation } from '../data'
import { useLiveQuery, type LiveQuery } from '../hooks/useLiveQuery'
import { useNow } from '../hooks/useNow'
import { playChime, unlockChime } from '../lib/chime'

export type ReservationRequests = {
  list: LiveQuery<Reservation[]>
  /** Pending requests still waiting for an answer (tab counter). */
  pendingCount: number
  /** Latest request that arrived while the page was open, until dismissed. */
  alert: Reservation | null
  dismissAlert: () => void
  /** False until the user touched the page once (browsers block sound before that). */
  soundReady: boolean
  now: number
}

/**
 * The pharmacy's reservations, live. A request that arrives while /pro is open rings
 * (sound + vibration), shows a banner, and puts the count in the tab title.
 */
export function useReservationRequests(pharmacyId: string): ReservationRequests {
  const now = useNow(15_000)
  const list = useLiveQuery(pharmacyId, () => getPharmacyReservations(pharmacyId), (cb) => subscribePharmacyReservations(pharmacyId, cb))
  const [alert, setAlert] = useState<Reservation | null>(null)
  const [soundReady, setSoundReady] = useState(false)
  const seen = useRef<Set<string> | null>(null)

  // New pending ids since the previous load = new requests (the first load only fills `seen`).
  useEffect(() => {
    if (list.state !== 'ok') return
    const fresh = list.data.filter((r) => r.status === 'pending' && !seen.current?.has(r.id))
    const firstLoad = seen.current === null
    seen.current = new Set(list.data.map((r) => r.id))
    if (!firstLoad && fresh.length > 0) {
      playChime()
      // eslint-disable-next-line react-hooks/set-state-in-effect -- reacting to data that arrived from Realtime
      setAlert(fresh[0])
    }
  }, [list])

  // Sound is allowed only after a first touch / key press on the page.
  useEffect(() => {
    const unlock = () => {
      unlockChime()
      setSoundReady(true)
      window.removeEventListener('pointerdown', unlock)
      window.removeEventListener('keydown', unlock)
    }
    window.addEventListener('pointerdown', unlock)
    window.addEventListener('keydown', unlock)
    return () => {
      window.removeEventListener('pointerdown', unlock)
      window.removeEventListener('keydown', unlock)
    }
  }, [])

  const pendingCount = list.state === 'ok' ? list.data.filter((r) => reservationStatusAt(r, now) === 'pending').length : 0

  // "(2) Dawaï": the count is visible from another tab.
  useEffect(() => {
    const base = document.title.replace(/^\(\d+\) /, '')
    document.title = pendingCount > 0 ? `(${pendingCount}) ${base}` : base
    return () => {
      document.title = document.title.replace(/^\(\d+\) /, '')
    }
  }, [pendingCount])

  return { list, pendingCount, alert, dismissAlert: () => setAlert(null), soundReady, now }
}
