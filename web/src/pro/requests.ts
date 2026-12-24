import { useCallback, useEffect, useRef, useState } from 'react'
import { DataError, getPharmacyReservations, reservationStatusAt, subscribePharmacyReservations, type Reservation } from '../data'
import { useLiveQuery, type LiveQuery } from '../hooks/useLiveQuery'
import { useNow } from '../hooks/useNow'
import { playChime, unlockChime } from '../lib/chime'

/** Safety net when a Realtime event is lost. */
const POLL_MS = 20_000

/** The server says the request is no longer in the state shown: the list was out of date. */
const STALE_CODES = ['not_pending', 'not_active', 'not_accepted', 'reservation_expired', 'not_found']

export function isStaleError(error: unknown): boolean {
  return error instanceof DataError && STALE_CODES.includes(error.code)
}

export type ReservationRequests = {
  list: LiveQuery<Reservation[]>
  /**
   * Runs an action (accept, reject, hand over), then reloads the shared list whatever the result,
   * so the home page, the requests page and the counters all agree. Rethrows the error.
   */
  act: (action: () => Promise<unknown>) => Promise<void>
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
export function useReservationRequests(pharmacyId: string | null): ReservationRequests {
  const now = useNow(15_000)
  // pharmacyId null (a viewer, 042): nothing is read, nothing is subscribed, no alert, no sound.
  const list = useLiveQuery(
    pharmacyId,
    () => getPharmacyReservations(pharmacyId ?? ''),
    (cb) => subscribePharmacyReservations(pharmacyId ?? '', cb),
    POLL_MS,
  )
  const { reload } = list
  const act = useCallback(
    async (action: () => Promise<unknown>) => {
      try {
        await action()
      } finally {
        await reload()
      }
    },
    [reload],
  )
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

  // Sound is allowed only after a first touch / key press on the page. Not `pointerdown`: the sound
  // hint disappears at that moment, and a button that moves mid-press loses the press.
  useEffect(() => {
    const unlock = () => {
      unlockChime()
      setSoundReady(true)
      window.removeEventListener('click', unlock)
      window.removeEventListener('keydown', unlock)
    }
    window.addEventListener('click', unlock)
    window.addEventListener('keydown', unlock)
    return () => {
      window.removeEventListener('click', unlock)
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

  // Answered meanwhile (here, or by a colleague): nothing left to announce.
  const alertOpen = alert !== null && list.state === 'ok' && list.data.some((r) => r.id === alert.id && reservationStatusAt(r, now) === 'pending')

  return { list, act, pendingCount, alert: alertOpen ? alert : null, dismissAlert: () => setAlert(null), soundReady, now }
}
