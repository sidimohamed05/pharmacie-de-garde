/*
 * A supplier's invoice file (Excel / CSV / Word table) → lines. Columns are found by their names and cells cleaned
 * with the importer's own tools (pro/bgte/parse.ts). Here « PU » / « prix unitaire » is the PURCHASE price.
 */
import { parseExpiry } from '../../lib/expiry.ts'
import { cip7ToCip13, cleanCell, cleanCode, codeKind, HEADER_SYNONYMS, isNameless, parseNumber } from '../bgte/parse.ts'
import { normalize } from '../import/text.ts'
import type { Table } from '../import/types.ts'

export type InvoiceRole = 'name' | 'code' | 'form' | 'dosage' | 'quantity' | 'cost' | 'costTotal' | 'sale' | 'saleTotal' | 'expiry' | 'lot'

const SYNONYMS: Record<InvoiceRole, string[]> = {
  name: HEADER_SYNONYMS.name,
  code: HEADER_SYNONYMS.code,
  form: HEADER_SYNONYMS.form,
  dosage: HEADER_SYNONYMS.dosage,
  expiry: HEADER_SYNONYMS.expiry,
  quantity: [...HEADER_SYNONYMS.stock, 'qte livree', 'quantite livree', 'qte facturee', 'nbre', 'nombre', 'boites', 'العدد', 'الكمية المستلمة'],
  cost: [
    ...HEADER_SYNONYMS.pump,
    'pu',
    'pu ht',
    'pu ttc',
    'pu achat',
    'pu.achat',
    'prix',
    'prix unitaire',
    'prix unit',
    'prix unitaire ht',
    'unit price',
    'price',
    'ثمن الشراء',
    'سعر الوحدة',
    'السعر',
  ],
  costTotal: ['total', 'total ht', 'total ttc', 'total achat', 'montant', 'montant ht', 'montant ttc', 'prix total', 'amount', 'الإجمالي', 'المجموع', 'المبلغ'],
  sale: [...HEADER_SYNONYMS.price.filter((s) => s !== 'pu'), 'pu public', 'sale price', 'سعر البيع للوحدة'],
  saleTotal: ['total vente', 'montant vente', 'total public', 'إجمالي البيع'],
  lot: ['lot', 'n lot', 'no lot', 'numero lot', 'numero de lot', 'num lot', 'batch', 'رقم الدفعة', 'الدفعة', 'رقم التشغيلة'],
}

const INDEX = new Map<string, InvoiceRole>()
for (const [role, list] of Object.entries(SYNONYMS) as [InvoiceRole, string[]][])
  for (const s of list) INDEX.set(normalize(s), role)

export function invoiceRole(text: string): InvoiceRole | null {
  const h = normalize(text)
  if (!h || h.length > 40) return null
  const exact = INDEX.get(h)
  if (exact) return exact
  let best: { role: InvoiceRole; len: number } | null = null
  for (const [syn, role] of INDEX)
    if (syn.length >= 3 && (h.startsWith(syn + ' ') || h.endsWith(' ' + syn)) && (!best || syn.length > best.len))
      best = { role, len: syn.length }
  return best?.role ?? null
}

type Columns = Partial<Record<InvoiceRole, number>>

/** The title line: the one naming at least the product and the quantity. */
export function findHeader(rows: string[][]): { headerRow: number; columns: Columns } | null {
  let best: { headerRow: number; columns: Columns; score: number } | null = null
  for (let i = 0; i < Math.min(rows.length, 80); i++) {
    const columns: Columns = {}
    rows[i].forEach((cell, c) => {
      const role = invoiceRole(cell ?? '')
      if (role && columns[role] === undefined) columns[role] = c
    })
    const score = Object.keys(columns).length
    if (columns.name !== undefined && columns.quantity !== undefined && (!best || score > best.score)) best = { headerRow: i, columns, score }
  }
  return best && { headerRow: best.headerRow, columns: best.columns }
}

export type InvoiceRow = {
  /** Line of the file, as Excel shows it. */
  line: number
  name: string
  form: string
  /** Every code of the line that can name the product (real barcodes; CIP7 as its CIP13 candidates). */
  codes: string[]
  quantity: number
  cost: number | null
  costTotal: number | null
  sale: number | null
  saleTotal: number | null
  expiry: string | null
  lot: string
}

export type ParsedInvoice = { columns: Columns; rows: InvoiceRow[]; skipped: number; badDates: number }

const TOTAL_LINE = /^(sous ?)?(totaux|total|totals|subtotal|net a payer|tva|remise|المجموع|الإجمالي)( |$)/
const amount = (text: string): number | null => {
  const n = parseNumber(text)
  return n !== null && n > 0 && n <= 10_000_000 ? Math.round(n * 100) / 100 : null
}

/** null: no line names both the product and the quantity. */
export function parseInvoiceTable(table: Table): ParsedInvoice | null {
  const header = findHeader(table.rows)
  if (!header) return null
  const { headerRow, columns } = header
  const get = (row: string[], role: InvoiceRole) => (columns[role] === undefined ? '' : cleanCell(row[columns[role]!]))
  const rows: InvoiceRow[] = []
  let skipped = 0
  let badDates = 0
  for (let i = headerRow + 1; i < table.rows.length; i++) {
    const row = table.rows[i]
    if (row.every((c) => cleanCell(c) === '')) continue
    let name = get(row, 'name')
    const number = parseNumber(get(row, 'quantity'))
    const quantity = number === null ? null : Math.round(number)
    // No product, a total line, a title repeated, or nothing delivered.
    if (isNameless(name) || TOTAL_LINE.test(normalize(name)) || INDEX.get(normalize(name)) === 'name' || !quantity || quantity < 1 || quantity > 100000) {
      skipped++
      continue
    }
    const dosage = get(row, 'dosage')
    if (dosage && !normalize(name).includes(normalize(dosage))) name = `${name} ${dosage}`
    const code = cleanCode(get(row, 'code'))
    const kind = codeKind(code)
    const dateText = get(row, 'expiry')
    const expiry = dateText ? parseExpiry(dateText) : null
    if (dateText && !expiry) badDates++
    rows.push({
      line: i + 1,
      name: name.slice(0, 200),
      form: get(row, 'form').slice(0, 200),
      codes: kind === 'gtin' ? [code] : kind === 'cip7' ? cip7ToCip13(code) : [],
      quantity,
      cost: amount(get(row, 'cost')),
      costTotal: amount(get(row, 'costTotal')),
      sale: amount(get(row, 'sale')),
      saleTotal: amount(get(row, 'saleTotal')),
      expiry,
      lot: get(row, 'lot').slice(0, 40),
    })
  }
  return { columns, rows, skipped, badDates }
}
