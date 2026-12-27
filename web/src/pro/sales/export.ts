import type { Ticket } from '../../data'
import type { Messages } from '../../i18n/ar'
import { buildWorkbook } from '../../lib/xlsx'
import { downloadBlob } from '../import/template'

/** Two sheets: one line per medicine sold (first, what opens), one line per transaction. The sale number links them. */
export async function downloadTickets(
  tickets: Ticket[],
  opts: { t: Messages; rtl: boolean; canSeeProfit: boolean; methodName: (code: string) => string; fileName: string },
) {
  const { t, rtl, canSeeProfit, methodName } = opts
  const tt = t.transactions
  const tk = t.tickets
  // Nouakchott = UTC.
  const when = (iso: string) => {
    const at = new Date(iso).toISOString()
    return [at.slice(0, 10), at.slice(11, 16)]
  }
  const codes = [...new Set(tickets.flatMap((r) => r.payments.map((p) => p.method)))].sort()
  const profit = (r: Ticket) => {
    const known = r.lines.filter((l) => l.profit !== null)
    return known.length ? Math.round(known.reduce((sum, l) => sum + l.profit!, 0) * 100) / 100 : null
  }
  // A return is its own line, negative, dated the day it was made (only those of the period).
  const back = tickets.flatMap((r) => (r.returns ?? []).filter((x) => x.in_period).map((x) => ({ sale: r, entry: x })))
  const sum = (values: (number | null)[]) => {
    const known = values.filter((v): v is number => v !== null)
    return known.length ? Math.round(known.reduce((a, b) => a + b, 0) * 100) / 100 : null
  }
  // A card listed only for its return was sold before the period: its sale belongs to that day's file.
  const sold = tickets.filter((r) => !r.at || r.sold_at === r.at)
  const methodsBack = back.flatMap((b) => b.entry.refunds.map((f) => f.method))
  for (const code of methodsBack) if (!codes.includes(code)) codes.push(code)
  // The names only: how much was paid by each method is in the transactions sheet.
  const paidWith = (list: { method: string }[]) => [...new Set(list.map((p) => methodName(p.method)))].join(' + ') || null
  const [buyHead, costHead, profitHead] = tt.headersMoney
  const transactions = {
    name: tt.sheet,
    rightToLeft: rtl,
    headers: [...tk.txHeaders, ...codes.map(methodName), tk.reference, ...(canSeeProfit ? [tt.profit] : [])],
    textColumns: [tk.txHeaders.length + codes.length],
    rows: [...sold.map((r) => [
      ...when(r.sold_at),
      r.id.slice(0, 8),
      r.source === 'sale' ? tt.sale : tt.res,
      r.seller ?? tt.deletedAccount,
      r.lines.length,
      r.total,
      r.discount,
      ...codes.map((c) => r.payments.find((p) => p.method === c)?.amount ?? null),
      r.payments.map((p) => p.reference).filter(Boolean).join(' / ') || null,
      ...(canSeeProfit ? [profit(r)] : []),
    ]),
    ...back.map(({ sale, entry }) => [
      ...when(entry.at),
      sale.id.slice(0, 8),
      t.returns.excelRow,
      entry.by ?? tt.deletedAccount,
      entry.lines.length,
      -entry.total,
      null,
      ...codes.map((c) => {
        const amount = sum(entry.refunds.filter((f) => f.method === c).map((f) => f.amount))
        return amount === null ? null : -amount
      }),
      null,
      ...(canSeeProfit ? [sum(entry.lines.map((l) => l.profit))] : []),
    ]),
    ],
  }
  const medicines = {
    name: tk.drugSheet,
    rightToLeft: rtl,
    headers: [...tk.drugHeaders, ...(canSeeProfit ? [profitHead] : []), ...tk.drugMoreHeaders, ...(canSeeProfit ? [buyHead, costHead] : [])],
    rows: [...sold.flatMap((r) =>
      r.lines.map((l) => [
        ...when(r.sold_at),
        r.id.slice(0, 8),
        r.seller ?? tt.deletedAccount,
        l.name,
        l.form,
        l.quantity,
        l.unit_price,
        l.amount,
        l.discount,
        paidWith(r.payments),
        ...(canSeeProfit ? [l.profit] : []),
        l.list_price,
        l.price_by,
        l.expires_on,
        ...(canSeeProfit ? [l.unit_cost, l.cost] : []),
      ]),
    ),
    ...back.flatMap(({ sale, entry }) =>
      entry.lines.map((l) => [
        ...when(entry.at),
        sale.id.slice(0, 8),
        entry.by ?? tt.deletedAccount,
        `${t.returns.excelRow}: ${l.name}`,
        l.form,
        -l.quantity,
        null,
        -l.amount,
        null,
        paidWith(entry.refunds),
        ...(canSeeProfit ? [l.profit] : []),
        null,
        null,
        null,
        ...(canSeeProfit ? [null, l.cost === null ? null : -l.cost] : []),
      ]),
    ),
    ],
  }
  const blob = await buildWorkbook([medicines, transactions])
  downloadBlob(blob, opts.fileName)
}
