import type { SupplierStatement } from '../../data'
import type { Messages } from '../../i18n/ar'
import { buildWorkbook, type Cell } from '../../lib/xlsx'
import { downloadBlob } from '../import/template'
import { statementLabel } from './statementLabel'

/** One sheet: the opening balance, then every movement with the balance after it. */
export async function downloadStatement(
  statement: SupplierStatement,
  opts: { t: Messages; rtl: boolean; methodName: (code: string) => string; fileName: string },
) {
  const { t, rtl, methodName } = opts
  const tp = t.purchases
  const opening: Cell[] = [statement.opening_date, tp.opening, null, null, null, statement.opening_balance]
  const blob = await buildWorkbook([
    {
      name: tp.statement,
      rightToLeft: rtl,
      headers: [tp.colDate, tp.colMove, tp.colRef, `${tp.colDebit} (${t.units.currency})`, `${tp.colCredit} (${t.units.currency})`, `${tp.colBalance} (${t.units.currency})`],
      textColumns: [2],
      rows: [
        opening,
        ...statement.rows.map((r): Cell[] => [
          r.day,
          statementLabel(r, tp, methodName),
          [r.ref, r.reference].filter(Boolean).join(' · ') || null,
          r.debit || null,
          r.credit || null,
          r.balance,
        ]),
        [null, tp.total, null, statement.total_debit, statement.total_credit, statement.balance],
      ],
    },
  ])
  downloadBlob(blob, opts.fileName)
}
