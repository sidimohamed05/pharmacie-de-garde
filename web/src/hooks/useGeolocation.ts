import { useCallback, useEffect, useState } from 'react'
import type { LatLng } from '../lib/geo'
import { canLocate, currentPosition } from '../lib/location'

export type Geo =
  | { state: 'locating' }
  | { state: 'ok'; pos: LatLng }
  /** The person refused (or the browser blocks it). */
  | { state: 'denied' }
  /** No GPS, timeout or other failure. */
  | { state: 'unavailable' }

/** Asks for the position once on mount; `retry` asks again (after a refusal, for example). */
export function useGeolocation(): { geo: Geo; retry: () => void } {
  const [geo, setGeo] = useState<Geo>(() => (canLocate() ? { state: 'locating' } : { state: 'unavailable' }))

  const request = useCallback(() => {
    if (!canLocate()) return
    void currentPosition({ timeout: 10000, maximumAge: 60000 }).then((r) =>
      setGeo(r.ok ? { state: 'ok', pos: r.pos } : { state: r.reason === 'denied' ? 'denied' : 'unavailable' }),
    )
  }, [])

  useEffect(() => {
    request()
  }, [request])

  const retry = useCallback(() => {
    setGeo({ state: 'locating' })
    request()
  }, [request])

  return { geo, retry }
}
