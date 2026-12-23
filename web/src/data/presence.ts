import { client, fail, failServer, subscribeTable } from './client'
import type { Unsubscribe } from './types'

/*
 * Pharmacist side: face references (never readable), clocking in / out, attendance.
 * The face comparison and the distance are computed by the server only.
 */

export type FaceDeviceKind = 'phone' | 'computer'
/** Null id and kind: references saved before devices were recorded (017). */
export type FaceDevice = { device_id: string | null; kind: FaceDeviceKind | null; enrolled_at: string }
export type FaceStatus = {
  enrolled: boolean
  references: number
  enrolled_at: string | null
  devices: FaceDevice[]
  max_devices: number
}

/** Whether the signed-in user has face references (never the data itself). */
export async function getFaceStatus(): Promise<FaceStatus> {
  const { data, error } = await client().rpc('my_face_status')
  if (error) failServer('getFaceStatus', error)
  return data as FaceStatus
}

/** Saves 1–10 references for this device (replaces only this device's). Explicit consent is required. */
export async function enrollFace(embeddings: number[][], device: { id: string; kind: FaceDeviceKind }): Promise<void> {
  const { error } = await client().rpc('enroll_face', {
    p_embeddings: embeddings,
    p_consent: true,
    p_device_id: device.id,
    p_device_kind: device.kind,
  })
  if (error) failServer('enrollFace', error)
}

/** Removes the references of one device (null = those saved before 017). */
export async function deleteMyFaceDevice(deviceId: string | null): Promise<void> {
  const { error } = await client().rpc('delete_my_face_device', { p_device_id: deviceId })
  if (error) failServer('deleteMyFaceDevice', error)
}

/** Removes the references of every device. */
export async function deleteMyFace(): Promise<void> {
  const { error } = await client().rpc('delete_my_face')
  if (error) failServer('deleteMyFace', error)
}

/** Result codes of check_in / check_out (004, 005). */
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

export type ClockResult = {
  result: ClockCode
  distance_m?: number | null
  radius_m?: number
  demo_mode?: boolean
  check_in_at?: string
  check_out_at?: string
}

/** Clock in or out with a face embedding and the GPS position (null if unknown). */
export async function clock(action: 'in' | 'out', embedding: number[], pos: { lat: number; lng: number } | null, pharmacyId: string | null = null): Promise<ClockResult> {
  const { data, error } = await client().rpc(action === 'in' ? 'check_in' : 'check_out', {
    p_embedding: embedding,
    p_lat: pos?.lat ?? null,
    p_lng: pos?.lng ?? null,
    p_pharmacy_id: pharmacyId,
  })
  if (error) failServer(action === 'in' ? 'checkIn' : 'checkOut', error)
  return data as ClockResult
}

export type OpenShift = { id: string; check_in_at: string } | null

/** The user's open shift at this pharmacy, or null (RLS: own rows). */
export async function getOpenShift(pharmacyId: string, userId: string): Promise<OpenShift> {
  const { data, error } = await client()
    .from('attendance')
    .select('id, check_in_at')
    .eq('pharmacy_id', pharmacyId)
    .eq('user_id', userId)
    .is('check_out_at', null)
    .maybeSingle()
  if (error) fail('getOpenShift', error)
  return (data as OpenShift) ?? null
}

/** The user's own attendance rows change (own clock in / out). */
export function subscribeMyAttendance(userId: string, onChange: () => void): Unsubscribe {
  return subscribeTable(`my-attendance-${userId}`, 'attendance', `user_id=eq.${userId}`, onChange)
}

/** People checked in right now (016): a number, never who or where. */
export async function getPresentCount(pharmacyId: string): Promise<number> {
  const { data, error } = await client().rpc('present_count', { p_pharmacy_id: pharmacyId })
  if (error) failServer('getPresentCount', error)
  return data as number
}

/** Attendance of the pharmacy changes (owner receives all; a worker only their own, RLS). */
export function subscribePharmacyAttendance(pharmacyId: string, onChange: () => void): Unsubscribe {
  return subscribeTable(`attendance-${pharmacyId}`, 'attendance', `pharmacy_id=eq.${pharmacyId}`, onChange)
}

export type Shift = {
  id: string
  user_id: string
  check_in_at: string
  check_out_at: string | null
  method: 'face' | 'pin'
  distance_m: number | null
  profile: { full_name: string | null; email: string | null } | null
}

/** Owner: shifts touching [start, end): started before the end, not finished before the start. */
export async function getShifts(pharmacyId: string, start: string, end: string): Promise<Shift[]> {
  const { data, error } = await client()
    .from('attendance')
    .select('id, user_id, check_in_at, check_out_at, method, distance_m, profile:profiles(full_name, email)')
    .eq('pharmacy_id', pharmacyId)
    .lt('check_in_at', end)
    .or(`check_out_at.is.null,check_out_at.gte.${start}`)
    .order('check_in_at', { ascending: false })
  if (error) fail('getShifts', error)
  return (data as unknown as Shift[] | null) ?? []
}
