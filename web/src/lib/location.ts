import type { LatLng } from './geo'
import { isNativeApp } from './native'

export type PositionFix = { ok: true; pos: LatLng; accuracy: number }
export type PositionFailure = { ok: false; reason: 'denied' | 'timeout' | 'unavailable' }

type Options = { timeout: number; maximumAge: number }

/**
 * One GPS fix, high accuracy. Never rejects. The only place that reads the position:
 * the browser API on the web, the geolocation plugin in the Android app (asks the permission itself).
 */
export async function currentPosition({ timeout, maximumAge }: Options): Promise<PositionFix | PositionFailure> {
  if (isNativeApp) {
    const { Geolocation } = await import('@capacitor/geolocation')
    try {
      let perm = await Geolocation.checkPermissions()
      if (perm.location !== 'granted' && perm.coarseLocation !== 'granted') perm = await Geolocation.requestPermissions()
      if (perm.location !== 'granted' && perm.coarseLocation !== 'granted') return { ok: false, reason: 'denied' }
    } catch {
      return { ok: false, reason: 'unavailable' } // location turned off in the phone settings
    }
    try {
      const p = await Geolocation.getCurrentPosition({ enableHighAccuracy: true, timeout, maximumAge })
      return { ok: true, pos: { lat: p.coords.latitude, lng: p.coords.longitude }, accuracy: p.coords.accuracy }
    } catch (error) {
      return { ok: false, reason: /time ?out/i.test(String((error as Error)?.message)) ? 'timeout' : 'unavailable' }
    }
  }
  if (!('geolocation' in navigator)) return { ok: false, reason: 'unavailable' }
  return new Promise((resolve) => {
    navigator.geolocation.getCurrentPosition(
      (p) => resolve({ ok: true, pos: { lat: p.coords.latitude, lng: p.coords.longitude }, accuracy: p.coords.accuracy }),
      (e) => resolve({ ok: false, reason: e.code === e.PERMISSION_DENIED ? 'denied' : e.code === e.TIMEOUT ? 'timeout' : 'unavailable' }),
      { enableHighAccuracy: true, timeout, maximumAge },
    )
  })
}

/** The position can be asked here (always in the app; on the web, if the browser has the API). */
export const canLocate = (): boolean => isNativeApp || 'geolocation' in navigator
