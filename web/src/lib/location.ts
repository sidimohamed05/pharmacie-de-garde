import { registerPlugin } from '@capacitor/core'
import type { LatLng } from './geo'
import { isNativeApp } from './native'
import type { SaleFix } from './saleLocation'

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

/**
 * Follows the position (GPS, high accuracy) until the returned function is called. Never throws:
 * failures come through `onFix` as { ok: false }. Works without a connection (GPS only).
 */
export function watchPosition(onFix: (fix: PositionFix | PositionFailure) => void): () => void {
  let stopped = false
  let stop = () => {}
  if (isNativeApp) {
    void (async () => {
      const { Geolocation } = await import('@capacitor/geolocation')
      try {
        let perm = await Geolocation.checkPermissions()
        if (perm.location !== 'granted' && perm.coarseLocation !== 'granted') perm = await Geolocation.requestPermissions()
        if (perm.location !== 'granted' && perm.coarseLocation !== 'granted') return onFix({ ok: false, reason: 'denied' })
      } catch {
        return onFix({ ok: false, reason: 'unavailable' })
      }
      const id = await Geolocation.watchPosition({ enableHighAccuracy: true, timeout: 20000, maximumAge: 5000 }, (p, error) => {
        if (stopped) return
        if (p) onFix({ ok: true, pos: { lat: p.coords.latitude, lng: p.coords.longitude }, accuracy: p.coords.accuracy })
        else if (error) onFix({ ok: false, reason: /time ?out/i.test(String((error as Error)?.message)) ? 'timeout' : 'unavailable' })
      })
      if (stopped) void Geolocation.clearWatch({ id })
      else stop = () => void Geolocation.clearWatch({ id })
    })()
    return () => {
      stopped = true
      stop()
    }
  }
  if (!('geolocation' in navigator)) {
    onFix({ ok: false, reason: 'unavailable' })
    return () => {}
  }
  const id = navigator.geolocation.watchPosition(
    (p) => onFix({ ok: true, pos: { lat: p.coords.latitude, lng: p.coords.longitude }, accuracy: p.coords.accuracy }),
    (e) => onFix({ ok: false, reason: e.code === e.PERMISSION_DENIED ? 'denied' : e.code === e.TIMEOUT ? 'timeout' : 'unavailable' }),
    { enableHighAccuracy: true, timeout: 20000, maximumAge: 5000 },
  )
  return () => navigator.geolocation.clearWatch(id)
}

// ---------------------------------------------------------------------------- the position of a sale (059)

/** Local plugin (SaleLocationPlugin.java): the geolocation plugin does not tell a mock position apart. */
const saleLocationPlugin = registerPlugin<{
  current(): Promise<{ lat: number; lng: number; accuracy: number; ageMs: number; mock: boolean }>
  openSettings(options: { app: boolean }): Promise<void>
}>('DawaiLocation')

/** One fresh, high accuracy fix for a sale. Never rejects. No tracking: one reading per call. */
export async function saleFix(): Promise<SaleFix> {
  if (!isNativeApp) {
    const fix = await currentPosition({ timeout: 15_000, maximumAge: 0 })
    return fix.ok ? { ok: true, ...fix.pos, accuracy: fix.accuracy, at: Date.now(), mock: false } : fix
  }
  try {
    const { Geolocation } = await import('@capacitor/geolocation')
    let perm = await Geolocation.checkPermissions()
    if (perm.location !== 'granted' && perm.coarseLocation !== 'granted') perm = await Geolocation.requestPermissions()
    if (perm.location !== 'granted' && perm.coarseLocation !== 'granted') return { ok: false, reason: 'denied' }
  } catch {
    return { ok: false, reason: 'off' } // the geolocation plugin throws when location is turned off
  }
  try {
    const { ageMs, ...fix } = await saleLocationPlugin.current()
    return { ok: true, ...fix, at: Date.now() - ageMs }
  } catch (error) {
    const code = (error as { code?: string }).code
    return { ok: false, reason: code === 'off' || code === 'denied' || code === 'timeout' ? code : 'unavailable' }
  }
}

/** Android app only: the phone's location settings (`off`), or this app's page (permission refused). */
export function openLocationSettings(reason: 'off' | 'denied'): Promise<void> {
  return saleLocationPlugin.openSettings({ app: reason === 'denied' }).catch(() => {})
}
