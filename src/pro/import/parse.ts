import { fold } from '../../lib/search'
import { isValidBarcode, normalizeBarcode } from '../../sell/scan'

/** Same limits as bulk_import_stock (009). */
export const MAX_IMPORT_ROWS = 2000
export const MAX_QUANTITY = 100000
const MAX_TEXT = 200

export type Column = 'name' | 'dci' | 'form' | 'barcode' | 'quantity'
export const COLUMNS: Column[] = ['name', 'dci', 'form', 'barcode', 'quantity']

/** Header titles recognised in any language (compared folded: no case, no accents). */
const HEADER_ALIASES: Record<Column, string[]> = {
  name: ['الاسم', 'الاسم التجاري', 'اسم الدواء', 'الدواء', 'nom', 'nom commercial', 'medicament', 'name', 'medicine', 'brand'],
  dci: ['المادة الفعالة', 'dci', 'substance active', 'principe actif', 'active ingredient', 'inn', 'generic'],
  form: ['الشكل والجرعة', 'الشكل', 'الجرعة', 'forme', 'forme et dosage', 'dosage', 'form', 'form and strength', 'strength'],
  barcode: ['الباركود', 'باركود', 'الرمز الشريطي', 'code-barres', 'code barres', 'code barre', 'ean', 'gtin', 'barcode'],
  quantity: ['الكمية', 'quantite', 'qte', 'stock', 'quantity', 'qty'],
}

const aliasToColumn = new Map<string, Column>()
for (const column of COLUMNS) for (const alias of HEADER_ALIASES[column]) aliasToColumn.set(fold(alias), column)

export type Cell = string | number | boolean | Date | null

/** Reads a .csv or .xlsx file into rows of raw cells, in the browser. Libraries load on demand. */
export async function readSpreadsheet(file: File): Promise<Cell[][]> {
  const lower = file.name.toLowerCase()
  if (lower.endsWith('.xlsx')) {
    const { readSheet } = await import('read-excel-file/browser')
    // Numbers come back as their exact text (a 13-digit barcode stays a 13-digit barcode).
    return (await readSheet<string>(file, { parseNumber: (s) => s })) as Cell[][]
  }
  if (lower.endsWith('.csv') || lower.endsWith('.txt')) {
    const { default: Papa } = await import('papaparse')
    const text = await decodeText(file)
    const result = Papa.parse<string[]>(text, { skipEmptyLines: 'greedy', delimitersToGuess: [',', ';', '\t', '|'] })
    return result.data
  }
  throw new ImportFileError('unsupported')
}

/** UTF-8 first; Excel on Windows often saves CSV as Windows-1256 (Arabic, also covers é/è/à/ç). */
async function decodeText(file: File): Promise<string> {
  const bytes = await file.arrayBuffer()
  try {
    return new TextDecoder('utf-8', { fatal: true }).decode(bytes).replace(/^﻿/, '')
  } catch {
    return new TextDecoder('windows-1256').decode(bytes)
  }
}

export type ImportFileErrorCode = 'unsupported' | 'unreadable' | 'noHeader' | 'empty' | 'tooMany'

export class ImportFileError extends Error {
  readonly code: ImportFileErrorCode
  constructor(code: ImportFileErrorCode) {
    super(code)
    this.code = code
  }
}

export type ParsedRow = {
  /** Line number in the file (1-based, as Excel shows it). */
  line: number
  name: string
  dci: string
  form: string
  barcode: string
  /** Null when the cell is not a valid quantity. */
  quantity: number | null
  /** Raw quantity text, to show what was in the file. */
  quantityText: string
}

function cellText(cell: Cell | undefined): string {
  if (cell === null || cell === undefined) return ''
  if (cell instanceof Date) return cell.toISOString().slice(0, 10)
  return String(cell)
}

/** Same rule as private.clean_text (009). */
export function cleanText(text: string): string {
  return text.replace(/\s+/g, ' ').trim()
}

/** Accepts 12, "12", "12.0", Arabic-Indic digits (١٢). Anything else → null. */
function parseQuantity(text: string): number | null {
  const ascii = text
    .replace(/[٠-٩]/g, (d) => String(d.charCodeAt(0) - 0x0660))
    .replace(/[۰-۹]/g, (d) => String(d.charCodeAt(0) - 0x06f0))
    .replace(/\s/g, '')
  const m = ascii.match(/^(\d{1,6})(?:[.,]0+)?$/)
  if (!m) return null
  const n = Number(m[1])
  return n <= MAX_QUANTITY ? n : null
}

/** Finds the header row (within the first 10 lines) and maps the data rows. */
export function toParsedRows(cells: Cell[][]): ParsedRow[] {
  const headerIndex = cells.slice(0, 10).findIndex((row) => {
    const found = new Set(row.map((c) => aliasToColumn.get(fold(cellText(c)))))
    return found.has('name') && found.has('quantity')
  })
  if (headerIndex < 0) throw new ImportFileError(cells.length === 0 ? 'empty' : 'noHeader')

  const positions = new Map<Column, number>()
  cells[headerIndex].forEach((c, i) => {
    const column = aliasToColumn.get(fold(cellText(c)))
    if (column && !positions.has(column)) positions.set(column, i)
  })
  const get = (row: Cell[], column: Column) => {
    const i = positions.get(column)
    return i === undefined ? '' : cleanText(cellText(row[i]))
  }

  const rows: ParsedRow[] = []
  cells.slice(headerIndex + 1).forEach((row, offset) => {
    if (row.every((c) => cleanText(cellText(c)) === '')) return
    const quantityText = get(row, 'quantity')
    rows.push({
      line: headerIndex + offset + 2,
      name: get(row, 'name'),
      dci: get(row, 'dci'),
      form: get(row, 'form'),
      barcode: get(row, 'barcode') ? normalizeBarcode(get(row, 'barcode')) : '',
      quantity: parseQuantity(quantityText),
      quantityText,
    })
  })
  if (rows.length === 0) throw new ImportFileError('empty')
  if (rows.length > MAX_IMPORT_ROWS) throw new ImportFileError('tooMany')
  return rows
}

// ---------------------------------------------------------------------------
// Preview: same matching as bulk_import_stock, so the owner sees what will happen.
// ---------------------------------------------------------------------------

export type CatalogMedicine = { id: string; name: string; dci: string | null; form: string | null; barcode: string | null }
export type ImportMode = 'replace' | 'add'

export type RowError =
  | 'nameMissing'
  | 'nameInvalid'
  | 'textTooLong'
  | 'quantityMissing'
  | 'quantityInvalid'
  | 'barcodeInvalid'
  | 'barcodeConflict'
  | 'duplicate'
  | 'totalTooHigh'

export type PreviewRow = ParsedRow &
  (
    | { status: 'catalog'; medicine: CatalogMedicine; linksBarcode: boolean; current: number | null; result: number }
    | { status: 'new'; current: null; result: number }
    | { status: 'error'; error: RowError; duplicateOf?: number }
  )

const nameKey = (name: string, form: string | null) => `${name.toLowerCase()}\u0000${(form ?? '').toLowerCase()}`

export function buildPreview(
  rows: ParsedRow[],
  catalog: CatalogMedicine[],
  stock: Map<string, number>,
  mode: ImportMode,
): PreviewRow[] {
  const byBarcode = new Map<string, CatalogMedicine>()
  const byName = new Map<string, CatalogMedicine>()
  for (const m of catalog) {
    if (m.barcode) byBarcode.set(m.barcode, m)
    byName.set(nameKey(m.name, m.form), m)
  }
  // Key of each accepted row (catalog id, or name+form for a new medicine) → its line.
  const seen = new Map<string, number>()

  return rows.map((row): PreviewRow => {
    const fail = (error: RowError, duplicateOf?: number): PreviewRow => ({ ...row, status: 'error', error, duplicateOf })

    if (!row.name) return fail('nameMissing')
    if (row.name.length < 2 || row.name.length > MAX_TEXT) return fail('nameInvalid')
    if (row.dci.length > MAX_TEXT || row.form.length > MAX_TEXT) return fail('textTooLong')
    if (!row.quantityText) return fail('quantityMissing')
    if (row.quantity === null) return fail('quantityInvalid')
    if (row.barcode && !isValidBarcode(row.barcode)) return fail('barcodeInvalid')

    let medicine = row.barcode ? byBarcode.get(row.barcode) : undefined
    let linksBarcode = false
    if (!medicine) {
      medicine = byName.get(nameKey(row.name, row.form || null))
      if (medicine && row.barcode) {
        if (medicine.barcode) return fail('barcodeConflict')
        linksBarcode = true
      }
    }

    const key = medicine ? medicine.id : nameKey(row.name, row.form || null)
    // A new medicine is also known by its barcode once created (the server matches it that way).
    const first = seen.get(key) ?? (!medicine && row.barcode ? seen.get(`barcode:${row.barcode}`) : undefined)
    if (first !== undefined) return fail('duplicate', first)
    seen.set(key, row.line)
    if (!medicine && row.barcode) seen.set(`barcode:${row.barcode}`, row.line)

    const current = medicine ? (stock.get(medicine.id) ?? null) : null
    const result = mode === 'add' ? (current ?? 0) + row.quantity : row.quantity
    if (result > MAX_QUANTITY) return fail('totalTooHigh')

    return medicine
      ? { ...row, status: 'catalog', medicine, linksBarcode, current, result }
      : { ...row, status: 'new', current: null, result }
  })
}
