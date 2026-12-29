import { client, failServer } from './client'
import type { ShiftWatch } from '../lib/shifts'
import type { CashDay } from './sales'

/*
 * Work shifts (080, 081). Times are "HH:MM" in Nouakchott. Server refusals are DataError('rejected') with the server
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

export type ShiftFigures = {
  shift_no: number
  from_at: string
  to_at: string
  operations: number
  /** Net of what was given back in the shift. */
  sales: number
  returns: number
  /** Sale payments less refunds, by method. */
  methods: { method: string; amount: number }[]
  /** What the drawer moved by: cash sales, refunds, payments to and from customers and suppliers. */
  cash_expected: number
  /** null: not for this person (a worker). */
  profit: number | null
  uncosted_sales: number | null
  closes: number
}
/** own_only: a worker, who sees his own sales. */
export type ShiftReport = { own_only: boolean; shifts: ShiftFigures[] }

/** Any member. A day without shifts comes as one. Errors: invalid_period. */
export async function getShiftReport(pharmacyId: string, day: string): Promise<ShiftReport> {
  const { data, error } = await client().rpc('shift_report', { p_pharmacy_id: pharmacyId, p_day: day })
  if (error) failServer('getShiftReport', error)
  return data as ShiftReport
}

/** getCashDay for one shift. Errors: invalid_shift. */
export async function getShiftCash(pharmacyId: string, day: string, shift: number): Promise<CashDay> {
  const { data, error } = await client().rpc('shift_cash', { p_pharmacy_id: pharmacyId, p_day: day, p_shift: shift })
  if (error) failServer('getShiftCash', error)
  return data as CashDay
}

/** closeCash for one shift. Errors: those of closeCash, and invalid_shift, shift_not_confirmed. */
export async function closeShift(
  pharmacyId: string,
  day: string,
  shift: number,
  counted: { method: string; counted: number }[],
  note: string,
  key: string,
): Promise<void> {
  const { error } = await client().rpc('close_shift', {
    p_pharmacy_id: pharmacyId,
    p_day: day,
    p_shift: shift,
    p_counted: counted,
    p_note: note || null,
    p_key: key,
  })
  if (error) failServer('closeShift', error)
}

/** 083. now: the server's clock. */
export type ShiftState = ShiftWatch & { now: string; day: string; shift_no: number; count: number }

/** Owner, co-owner, worker. Errors: not_member, viewer_read_only, subscription_inactive. */
export async function getShiftState(pharmacyId: string): Promise<ShiftState> {
  const { data, error } = await client().rpc('shift_state', { p_pharmacy_id: pharmacyId })
  if (error) failServer('getShiftState', error)
  return data as ShiftState
}

/** Begins the next shift now. Errors: invalid_shift, shift_not_due, shift_confirm_late. */
export async function confirmShift(pharmacyId: string, day: string, shift: number): Promise<void> {
  const { error } = await client().rpc('confirm_shift', { p_pharmacy_id: pharmacyId, p_day: day, p_shift: shift })
  if (error) failServer('confirmShift', error)
}

/** minutes: 5, 10, 15 or 30, never past the delay. Errors: those of confirmShift, and invalid_input. */
export async function snoozeShift(pharmacyId: string, day: string, shift: number, minutes: number): Promise<void> {
  const { error } = await client().rpc('snooze_shift', { p_pharmacy_id: pharmacyId, p_day: day, p_shift: shift, p_minutes: minutes })
  if (error) failServer('snoozeShift', error)
}
