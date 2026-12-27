import { getFaceStatus, getOpenShift, type FaceStatus, type OpenShift } from '../data'
import type { LatLng } from '../lib/geo'
import { currentPosition } from '../lib/location'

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

/** A fix this recent is taken as it is; a retry asks the GPS again (maximumAge 0). */
export const POSITION_MAX_AGE_MS = 30_000

/** One GPS fix, at most `maximumAge` old. Never rejects. */
export async function getPosition(maximumAge = POSITION_MAX_AGE_MS): Promise<PositionResult> {
  const r = await currentPosition({ timeout: 15000, maximumAge })
  return r.ok ? r : { ok: false, reason: r.reason === 'denied' ? 'denied' : 'unavailable' }
}
