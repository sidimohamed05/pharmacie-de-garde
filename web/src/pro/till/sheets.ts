import type { CashClose } from '../../data'
import type { Messages } from '../../i18n/ar'
import type { Sheet } from '../../lib/xlsx'

/** The closings of a day, a line per method. The shift column appears when a closing is of one shift. */
export function closesSheet(closes: CashClose[], t: Messages, dir: string, name: (code: string) => string): Sheet {
  const tc = t.till
  const shifts = closes.some((c) => c.shift_no)
  return {
    name: tc.sheetCloses,
    rightToLeft: dir === 'rtl',
    headers: [tc.date, ...(shifts ? [t.shifts.shift] : []), tc.by, tc.method, tc.expected, tc.counted, tc.difference, tc.note],
    rows: closes.flatMap((c) =>
      c.lines.map((l) => [
        new Date(c.closed_at).toISOString().slice(0, 16).replace('T', ' '),
        ...(shifts ? [c.shift_no ?? t.shifts.wholeDay] : []),
        c.by,
        name(l.method),
        l.expected,
        l.counted,
        l.difference,
        c.note,
      ]),
    ),
  }
}
