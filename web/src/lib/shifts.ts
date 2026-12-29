/** Work shifts (080): the rules of the settings form, the same as set_shift_settings checks. Times are "HH:MM". */

export const SHIFT_DEFAULTS: Record<number, string[]> = { 1: ['00:00'], 2: ['08:00', '16:00'], 3: ['00:00', '08:00', '16:00'] }

const minutes = (time: string) => {
  const m = /^([01]\d|2[0-3]):([0-5]\d)$/.exec(time)
  return m ? Number(m[1]) * 60 + Number(m[2]) : null
}

/** 1 to 3 rising times, each at least an hour after the one before and more than the delay. */
export function validShifts(starts: string[], maxDelay: number) {
  if (starts.length < 1 || starts.length > 3 || !Number.isInteger(maxDelay) || maxDelay < 0 || maxDelay > 180) return false
  return starts.every((time, i) => {
    const at = minutes(time)
    if (at === null) return false
    if (i === 0) return true
    const gap = at - (minutes(starts[i - 1]) ?? Number.NaN)
    return gap >= 60 && gap > maxDelay
  })
}

/** What each shift covers: the first one from midnight, the last one until midnight. */
export function shiftRanges(starts: string[]) {
  return starts.map((_, i) => ({ from: i === 0 ? '00:00' : starts[i], to: starts[i + 1] ?? '00:00' }))
}

type Figures = { shift_no: number; from_at: string; to_at: string; operations: number; sales: number; returns: number; cash_expected: number; profit: number | null }

/** The shift to open first: the one running at `now`, else the first. */
export function shiftAt(shifts: Figures[], now: Date) {
  const at = now.getTime()
  return (shifts.find((s) => at >= Date.parse(s.from_at) && at < Date.parse(s.to_at)) ?? shifts[0]).shift_no
}

/** The day, to the cent: the sum of its shifts. */
export function dayTotals(shifts: Figures[]) {
  const sum = (pick: (s: Figures) => number) => shifts.reduce((cents, s) => cents + Math.round(pick(s) * 100), 0) / 100
  return {
    operations: sum((s) => s.operations),
    sales: sum((s) => s.sales),
    returns: sum((s) => s.returns),
    cash_expected: sum((s) => s.cash_expected),
    profit: shifts.some((s) => s.profit === null) ? null : sum((s) => s.profit!),
  }
}

/** 083: what shift_state answers, as far as the prompt needs it. */
export type ShiftWatch = {
  pending: { day: string; shift_no: number; planned_end: string; expires_at: string; snoozed_until: string | null } | null
  next: { planned_end: string } | null
}

/** Postponements offered, in minutes (the server accepts no other). */
export const SNOOZE_MINUTES = [5, 10, 15, 30]

/** What to show at `now` (the server's clock): nothing, the question, or how long the question is postponed. */
export function promptAt(state: ShiftWatch, now: number) {
  const p = state.pending
  if (!p || now >= Date.parse(p.expires_at)) return null
  const until = p.snoozed_until ? Date.parse(p.snoozed_until) : 0
  return {
    pending: p,
    late: Math.max(0, Math.floor((now - Date.parse(p.planned_end)) / 60000)),
    /** Minutes before the question comes back; 0: ask now. */
    wait: until > now ? Math.ceil((until - now) / 60000) : 0,
  }
}

/** In how many ms to read the state again: at its next turning point, and often enough to hear other devices. */
export function refreshIn(state: ShiftWatch, now: number) {
  const moments = [state.next?.planned_end, state.pending?.snoozed_until, state.pending?.expires_at]
    .filter((m): m is string => !!m)
    .map((m) => Date.parse(m) - now)
    .filter((ms) => ms > 0)
  return Math.max(1000, Math.min(state.pending ? 30_000 : 300_000, ...moments))
}
