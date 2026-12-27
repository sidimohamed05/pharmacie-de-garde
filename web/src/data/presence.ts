import type { SalePosition } from '../lib/saleLocation'
import { client, fail, failServer, subscribeTable } from './client'
import type { Unsubscribe } from './types'

/*
 * Pharmacist side: clocking in / out and attendance. Arriving, the server checks the position (072):
 * the same rules as a sale inside the pharmacy, with the attendance radius. Leaving, it checks none.
 */

/** Result codes of clock_in_here / clock_out_here (072). */
export type ClockCode =
  | 'ok'
  | 'too_far'
  | 'already_checked_in'
  | 'not_checked_in'
  | 'location_required'
  | 'location_stale'
  | 'location_inaccurate'
  | 'mock_location'
  | 'pharmacy_location_missing'

export type ClockResult = {
  result: ClockCode
  distance_m?: number | null
  radius_m?: number
  check_in_at?: string
  check_out_at?: string
}

/** Clock in or out. `location` null = no fix (always when leaving); `device`: an approved computer needs none. */
export async function clock(action: 'in' | 'out', pharmacyId: string, location: SalePosition | null, device: string | null): Promise<ClockResult> {
  const { data, error } = await client().rpc(action === 'in' ? 'clock_in_here' : 'clock_out_here', {
    p_pharmacy_id: pharmacyId,
    p_location: location,
    p_device: device,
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
  method: 'gps' | 'face' | 'pin'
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
