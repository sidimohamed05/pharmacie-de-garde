import type { StatementRow } from '../../data'
import type { Messages } from '../../i18n/ar'

/** What a line of the statement is: « invoice », « payment · cash », « return ». */
export function statementLabel(
  row: StatementRow,
  tp: Messages['purchases'],
  noCash: Messages['noCash'],
  methodName: (code: string) => string,
): string {
  // 084: said first, so it is never read as money paid.
  if (row.settle_reason) return `${noCash.settle} · ${noCash.settleReasons[row.settle_reason]}`
  if (row.kind === 'payment') return `${tp.moves.payment} · ${methodName(row.method ?? 'cash')}`
  return tp.moves[row.kind]
}
