import type { StatementRow } from '../../data'
import type { Messages } from '../../i18n/ar'

/** What a line of the statement is: « invoice », « payment · cash », « return ». */
export function statementLabel(row: StatementRow, tp: Messages['purchases'], methodName: (code: string) => string): string {
  if (row.kind === 'payment') return `${tp.moves.payment} · ${methodName(row.method ?? 'cash')}`
  return tp.moves[row.kind]
}
