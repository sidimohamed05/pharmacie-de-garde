import { useCallback, useEffect, useState } from 'react'
import type { LatLng } from '../lib/geo'

export type Geo =
  | { state: 'locating' }
  | { state: 'ok'; pos: LatLng }
  /** The person refused (or the browser blocks it). */
  | { state: 'denied' }
  /** No GPS, timeout or other failure. */
  | { state: 'unavailable' }

/** Asks for the position once on mount; `retry` asks again (after a refusal, for example). */
export function useGeolocation(): { geo: Geo; retry: () => void } {
  const [geo, setGeo] = useState<Geo>(() => ('geolocation' in navigator ? { state: 'locating' } : { state: 'unavailable' }))

  const request = useCallback(() => {
    if (!('geolocation' in navigator)) return
    navigator.geolocation.getCurrentPosition(
      (p) => setGeo({ state: 'ok', pos: { lat: p.coords.latitude, lng: p.coords.longitude } }),
      (e) => setGeo({ state: e.code === e.PERMISSION_DENIED ? 'denied' : 'unavailable' }),
      { enableHighAccuracy: true, timeout: 10000, maximumAge: 60000 },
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
