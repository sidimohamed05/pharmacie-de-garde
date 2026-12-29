import { client, failServer } from './client'

/*
 * Work shifts (080). Times are "HH:MM" in Nouakchott. Server refusals are DataError('rejected') with the server
 * key as message.
 */

export type ShiftPlan = { starts: string[]; max_delay_minutes: number }

export type ShiftSettings = ShiftPlan & {
  can_edit: boolean
  /** false: never set, the pharmacy works by day. */
  configured: boolean
  /** A change that applies from a later day. */
  pending: (ShiftPlan & { effective_from: string }) | null
}

/** Owner, co-owner, worker. Errors: not_member, viewer_read_only, subscription_inactive. */
export async function getShiftSettings(pharmacyId: string): Promise<ShiftSettings> {
  const { data, error } = await client().rpc('get_shift_settings', { p_pharmacy_id: pharmacyId })
  if (error) failServer('getShiftSettings', error)
  return data as ShiftSettings
}

/** Owner / co-owner; applies from the next day. Errors: not_owner, invalid_shifts, subscription_inactive. */
export async function setShiftSettings(pharmacyId: string, starts: string[], maxDelayMinutes: number): Promise<{ effective_from: string }> {
  const { data, error } = await client().rpc('set_shift_settings', {
    p_pharmacy_id: pharmacyId,
    p_starts: starts,
    p_max_delay_minutes: maxDelayMinutes,
  })
  if (error) failServer('setShiftSettings', error)
  return data as { effective_from: string }
}
