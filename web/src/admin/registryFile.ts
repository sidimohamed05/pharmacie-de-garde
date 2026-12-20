import type { RegistryFileLine } from '../data'
import { readCsv } from '../pro/import/extract/csv'

const REQUIRED = ['n', 'nom', 'dci', 'forme', 'titulaire', 'source', 'prix_public_mru'] as const
const NUMBERS = ['prix_devise', 'pght', 'camec', 'prix_grossiste', 'prix_public_mru'] as const
const COLUMNS = [...REQUIRED, 'prix_devise', 'devise', 'pght', 'camec', 'prix_grossiste', 'a_verifier'] as const
const MAX_LINES = 20_000

export type RegistryFileErrorCode = 'not_csv' | 'columns' | 'empty' | 'too_many' | 'line' | 'unreadable'

export class RegistryFileError extends Error {
  readonly code: RegistryFileErrorCode
  /** Missing columns, or the line numbers that are wrong. */
  readonly detail: string
  constructor(code: RegistryFileErrorCode, detail = '') {
    super(code)
    this.code = code
    this.detail = detail
  }
}

/** Reads the CSV of scripts/parse_registry.py in the browser. Throws RegistryFileError. */
export async function readRegistryFile(file: File): Promise<RegistryFileLine[]> {
  if (!/\.csv$/i.test(file.name)) throw new RegistryFileError('not_csv')
  const [table] = await readCsv(file)
  const header = (table.rows[0] ?? []).map((h) => h.toLowerCase())
  const missing = REQUIRED.filter((c) => !header.includes(c))
  if (missing.length > 0) throw new RegistryFileError('columns', missing.join(', '))

  const at = Object.fromEntries(COLUMNS.map((c) => [c, header.indexOf(c)])) as Record<(typeof COLUMNS)[number], number>
  const lines = table.rows
    .slice(1)
    .filter((row) => row.some((cell) => cell !== ''))
    .map((row) => Object.fromEntries(COLUMNS.map((c) => [c, at[c] < 0 ? '' : (row[at[c]] ?? '')])) as RegistryFileLine)
  if (lines.length === 0) throw new RegistryFileError('empty')
  if (lines.length > MAX_LINES) throw new RegistryFileError('too_many')

  // Same rules as the server (020), so that nothing is sent when a line is wrong.
  const seen = new Set<string>()
  const bad: string[] = []
  for (const line of lines) {
    const wrong =
      !/^\d{1,6}$/.test(line.n) ||
      seen.has(line.n) ||
      line.nom.length < 2 ||
      line.nom.length > 200 ||
      NUMBERS.some((c) => !/^(\d{1,9}(\.\d{1,6})?)?$/.test(line[c]))
    if (wrong) bad.push(line.n || '?')
    seen.add(line.n)
  }
  if (bad.length > 0) throw new RegistryFileError('line', bad.slice(0, 5).join(', ') + (bad.length > 5 ? '…' : ''))
  return lines
}

const MONTHS = ['janvier', 'fevrier', 'mars', 'avril', 'mai', 'juin', 'juillet', 'aout', 'septembre', 'octobre', 'novembre', 'decembre']

/** "…_mars2026.csv" → "2026-03"; '' when the name does not say. */
export function monthFromFileName(name: string): string {
  const plain = name.normalize('NFD').replace(/\p{M}/gu, '').toLowerCase()
  const m = plain.match(new RegExp(`(${MONTHS.join('|')})[\\s_-]*(20\\d\\d)`))
  return m ? `${m[2]}-${String(MONTHS.indexOf(m[1]) + 1).padStart(2, '0')}` : ''
}
