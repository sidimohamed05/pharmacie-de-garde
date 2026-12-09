import type { LatLng } from '../lib/geo'
import { supabase } from '../lib/supabase'

export type FaceStatus = { enrolled: boolean; references: number; enrolled_at: string | null }

/** Whether the signed-in user has face references (never the data itself). */
export async function fetchFaceStatus(): Promise<FaceStatus | null> {
  const { data, error } = await supabase.rpc('my_face_status')
  if (error) {
    console.error('[face-status]', error)
    return null
  }
  return data as FaceStatus
}

export type OpenShift = { id: string; check_in_at: string } | null

/** The user's current open shift at this pharmacy, if any (RLS: own rows). */
export async function fetchOpenShift(pharmacyId: string, userId: string): Promise<OpenShift | undefined> {
  const { data, error } = await supabase
    .from('attendance')
    .select('id, check_in_at')
    .eq('pharmacy_id', pharmacyId)
    .eq('user_id', userId)
    .is('check_out_at', null)
    .maybeSingle()
  if (error) {
    console.error('[shift]', error)
    return undefined
  }
  return (data as OpenShift) ?? null
}

/** Result codes returned by check_in / check_out (004). */
export type ClockCode =
  | 'ok'
  | 'face_mismatch'
  | 'too_far'
  | 'no_face_enrolled'
  | 'already_checked_in'
  | 'not_checked_in'
  | 'location_required'
  | 'pharmacy_location_missing'
  | 'invalid_embedding'

export type ClockResult = { result: ClockCode; distance_m?: number | null; radius_m?: number; demo_mode?: boolean }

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
