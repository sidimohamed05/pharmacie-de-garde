import type { GtiRow } from '../../data'
import type { Table } from '../import/types'

/*
 * GTI's exports about the parties. Each kind of file is recognised by its headings; today the payments follow-up
 * (« Suivi des Paies »). A file of balances or of supplier cards is one more entry of READERS with its own `kind`.
 */

export type GtiFile = { kind: 'dues'; rows: GtiRow[] }

const plain = (text: string) =>
  text
    .normalize('NFD')
    .replace(/[̀-ͯ]/g, '')
    .toLowerCase()
    .trim()

/** The first line (in the first 40) that has every wanted heading, and where each one is. */
function findHeader<K extends string>(table: Table, wanted: Record<K, RegExp>, optional: NoInfer<K>[] = []) {
  for (let line = 0; line < Math.min(40, table.rows.length); line++) {
    const cells = table.rows[line].map(plain)
    const columns = {} as Record<K, number>
    let found = true
    for (const key of Object.keys(wanted) as K[]) {
      columns[key] = cells.findIndex((c) => wanted[key].test(c))
      if (columns[key] < 0 && !optional.includes(key)) found = false
    }
    if (found) return { line, columns }
  }
  return null
}

/** « 1 234,50 », « 1234.5 » → « 1234.5 »; anything else is left as it is (the server leaves the line out). */
export function gtiAmount(text: string): string {
  const compact = text.replace(/[\s  ]/g, '')
  return compact.includes(',') && !compact.includes('.') ? compact.replace(',', '.') : compact.replace(/,/g, '')
}

/** « 05/03/2026 » → « 2026-03-05 »; an ISO date (a real date cell) stays. */
export function gtiDate(text: string): string {
  const m = /^(\d{1,2})[/.-](\d{1,2})[/.-](\d{4})$/.exec(text.trim())
  if (m) return `${m[3]}-${m[2].padStart(2, '0')}-${m[1].padStart(2, '0')}`
  return text.trim().slice(0, 10)
}

function readDues(table: Table): GtiFile | null {
  const header = findHeader(
    table,
    { code: /^code/, amount: /^montant/, due: /exigibilite|echeance/, party: /^(debiteur|crediteur|tiers)/, user: /^utilisateur/ },
    ['user'],
  )
  if (!header) return null
  const { line, columns } = header
  const rows: GtiRow[] = []
  for (const cells of table.rows.slice(line + 1)) {
    const code = (cells[columns.code] ?? '').trim()
    const party = (cells[columns.party] ?? '').trim()
    // The page totals and blank lines of the report have neither.
    if (!code && !party) continue
    rows.push({
      code,
      party,
      amount: gtiAmount(cells[columns.amount] ?? ''),
      due: gtiDate(cells[columns.due] ?? ''),
      user: columns.user >= 0 ? (cells[columns.user] ?? '').trim() : '',
    })
  }
  return rows.length > 0 ? { kind: 'dues', rows } : null
}

const READERS = [readDues]

export function parseGtiFile(tables: Table[]): GtiFile | null {
  for (const read of READERS) {
    for (const table of tables) {
      const file = read(table)
      if (file) return file
    }
  }
  return null
}
