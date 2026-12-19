import { getFaceStatus, getOpenShift, type FaceStatus, type OpenShift } from '../data'
import type { LatLng } from '../lib/geo'

export type { ClockCode, ClockResult, FaceStatus, OpenShift } from '../data'

/** Face status, or null if it could not be read (logged by the data layer). */
export function fetchFaceStatus(): Promise<FaceStatus | null> {
  return getFaceStatus().catch(() => null)
}

/** Open shift (null = none), or undefined if it could not be read. */
export function fetchOpenShift(pharmacyId: string, userId: string): Promise<OpenShift | undefined> {
  return getOpenShift(pharmacyId, userId).catch(() => undefined)
}

export type PositionResult = { ok: true; pos: LatLng; accuracy: number } | { ok: false; reason: 'denied' | 'unavailable' }

/** One fresh GPS fix. Never rejects. */
export function getPosition(): Promise<PositionResult> {
  return new Promise((resolve) => {
    if (!('geolocation' in navigator)) {
      resolve({ ok: false, reason: 'unavailable' })
      return
    }
    navigator.geolocation.getCurrentPosition(
      (p) => resolve({ ok: true, pos: { lat: p.coords.latitude, lng: p.coords.longitude }, accuracy: p.coords.accuracy }),
      (e) => resolve({ ok: false, reason: e.code === e.PERMISSION_DENIED ? 'denied' : 'unavailable' }),
      { enableHighAccuracy: true, timeout: 15000, maximumAge: 0 },
    )
  })
}
