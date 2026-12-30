import { addDays, nouakchottToday } from '../lib/days'
import type { Period, PeriodKind } from './period'

/** The dates of a ready-made period, ending today. */
export function presetPeriod(kind: Exclude<PeriodKind, 'custom'>): Period {
  const today = nouakchottToday()
  return { kind, from: kind === 'today' ? today : addDays(today, -(Number(kind) - 1)), to: today }
}
