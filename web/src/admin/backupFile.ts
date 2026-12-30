import type { PharmacyBackup } from '../data'
import { buildWorkbook, type Cell, type Sheet } from '../lib/xlsx'
import { saveFile } from '../lib/saveFile'

type Row = Record<string, unknown>

/** Excel refuses a longer cell; the JSON file keeps everything. */
const CELL_LIMIT = 32000

function cell(value: unknown): Cell {
  if (value === null || value === undefined) return null
  if (typeof value === 'number') return value
  const text = typeof value === 'object' ? JSON.stringify(value) : String(value)
  return text.length > CELL_LIMIT ? `${text.slice(0, CELL_LIMIT)}…` : text
}

function sheet(name: string, rows: Row[]): Sheet {
  const headers = [...new Set(rows.flatMap((r) => Object.keys(r)))]
  return { name, headers, rows: rows.map((r) => headers.map((h) => cell(r[h]))) }
}

const fileName = (backup: PharmacyBackup, extension: string) =>
  `dawai-backup-${String(backup.pharmacy.id).slice(0, 8)}-${backup.exported_at.slice(0, 10)}.${extension}`

/** One sheet per table that has rows. */
export async function saveBackupExcel(backup: PharmacyBackup): Promise<void> {
  const sheets = [
    sheet('pharmacy', [backup.pharmacy]),
    sheet('accounts', backup.accounts),
    ...Object.entries(backup.tables)
      .filter(([, rows]) => rows.length > 0)
      .map(([name, rows]) => sheet(name, rows)),
  ]
  await saveFile(await buildWorkbook(sheets), fileName(backup, 'xlsx'))
}

export async function saveBackupJson(backup: PharmacyBackup): Promise<void> {
  await saveFile(new Blob([JSON.stringify(backup, null, 2)], { type: 'application/json' }), fileName(backup, 'json'))
}
