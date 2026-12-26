import type { Ticket } from '../../data'
import type { Messages } from '../../i18n/ar'
import { buildWorkbook } from '../../lib/xlsx'
import { downloadBlob } from '../import/template'

/** Two sheets: one line per transaction, one line per medicine sold. The sale number links them. */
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
  const blob = await buildWorkbook([
    {
      name: tt.sheet,
      rightToLeft: rtl,
      headers: [...tk.txHeaders, ...codes.map(methodName), tk.reference, ...(canSeeProfit ? [tt.profit] : [])],
      textColumns: [tk.txHeaders.length + codes.length],
      rows: tickets.map((r) => [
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
    },
    {
      name: tk.drugSheet,
      rightToLeft: rtl,
      headers: [...tk.drugHeaders, ...(canSeeProfit ? tt.headersMoney : [])],
      rows: tickets.flatMap((r) =>
        r.lines.map((l) => [
          ...when(r.sold_at),
          r.id.slice(0, 8),
          l.name,
          l.form,
          l.quantity,
          l.list_price,
          l.unit_price,
          l.discount,
          l.amount,
          l.price_by,
          l.expires_on,
          ...(canSeeProfit ? [l.unit_cost, l.cost, l.profit] : []),
        ]),
      ),
    },
  ])
  downloadBlob(blob, opts.fileName)
}
