/*
 * A supplier's invoice file (Excel / CSV / Word table) → lines. Columns are found by their names and cells cleaned
 * with the importer's own tools (pro/bgte/parse.ts). Here « PU » / « prix unitaire » is the PURCHASE price.
 */
import { parseExpiry } from '../../lib/expiry.ts'
import { cip7ToCip13, cleanCell, cleanCode, codeKind, HEADER_SYNONYMS, isNameless, parseNumber } from '../bgte/parse.ts'
import { normalize } from '../import/text.ts'
import type { Table } from '../import/types.ts'

export type InvoiceRole = 'free' | 'supplierCode' | 'publicPrice' | 'name' | 'code' | 'form' | 'dosage' | 'quantity' | 'cost' | 'costTotal' | 'discount' | 'sale' | 'saleTotal' | 'expiry' | 'lot'

/** « PVP » and its spellings: the supplier's suggestion, not the pharmacy's sale price. */
const PUBLIC_PRICE = ['pvp', 'prix public', 'ppv', 'prix public conseille', 'prix public suggere', 'suggested public price', 'سعر العموم المقترح']

const SYNONYMS: Record<InvoiceRole, string[]> = {
  name: HEADER_SYNONYMS.name,
  free: ['gratuit', 'gratuits', 'gratuite', 'qte gratuite', 'quantite gratuite', 'ug', 'u g', 'unites gratuites', 'free', 'free qty', 'bonus', 'مجاني', 'الوحدات المجانية'],
  supplierCode: [...HEADER_SYNONYMS.ref, 'code fournisseur', 'code interne', 'رمز المورد'],
  publicPrice: PUBLIC_PRICE,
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
  sale: [...HEADER_SYNONYMS.price.filter((s) => s !== 'pu' && !PUBLIC_PRICE.includes(s)), 'pu public', 'sale price', 'سعر البيع للوحدة'],
  saleTotal: ['total vente', 'montant vente', 'total public', 'إجمالي البيع'],
  // « Remise % » and « Remise (MRU) » are the same column name: the header is read again for which of the two.
  discount: ['remise', 'rem', 'taux remise', 'montant remise', 'remise ligne', 'discount', 'rabais', 'الخصم', 'خصم', 'التخفيض'],
  lot: ['lot', 'n lot', 'no lot', 'numero lot', 'numero de lot', 'num lot', 'batch', 'رقم الدفعة', 'الدفعة', 'رقم التشغيلة'],
}

const INDEX = new Map<string, InvoiceRole>()
for (const [role, list] of Object.entries(SYNONYMS) as [InvoiceRole, string[]][])
  for (const s of list) INDEX.set(normalize(s), role)

/** Columns in the old ouguiya (« A-UM », « MRO ») are never read. */
const OLD_CURRENCY = /(^|[^a-z])(a[\s.\-_/]{0,2}um|mro)([^a-z]|$)/i

export function invoiceRole(text: string): InvoiceRole | null {
  if (OLD_CURRENCY.test(text)) return null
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
  /** The boxes paid for. */
  quantity: number
  /** Free boxes: their own column, or a line at price 0. */
  free: number
  supplierCode: string
  publicPrice: number | null
  cost: number | null
  costTotal: number | null
  sale: number | null
  saleTotal: number | null
  expiry: string | null
  lot: string
  /** The « Remise » of the line as written (0 / none = null). */
  discount: number | null
}

export type ParsedInvoice = {
  columns: Columns
  rows: InvoiceRow[]
  skipped: number
  badDates: number
  /** How to read the discounts; null = the file has none. */
  discountKind: 'percent' | 'amount' | null
  /** true: neither the header nor the totals say it: the preview lets the user choose. */
  discountGuessed: boolean
}

const near = (a: number, b: number) => Math.abs(a - b) <= 0.05

/** Percent or amount: the header or the cells say it, else the line totals, else a guess (percent up to 100). */
function discountKindOf(header: string, cells: string[], rows: InvoiceRow[]): { kind: 'percent' | 'amount'; guessed: boolean } {
  if (header.includes('%') || cells.some((c) => c.includes('%'))) return { kind: 'percent', guessed: false }
  if (/montant|amount|mru|mro|مبلغ|أوقية/i.test(header)) return { kind: 'amount', guessed: false }
  let percent = 0
  let amountOff = 0
  for (const r of rows) {
    if (r.discount === null || r.cost === null || r.costTotal === null) continue
    const gross = r.cost * r.quantity
    if (near(gross * (1 - r.discount / 100), r.costTotal)) percent++
    if (near(gross - r.discount, r.costTotal)) amountOff++
  }
  if (percent !== amountOff) return { kind: percent > amountOff ? 'percent' : 'amount', guessed: false }
  return { kind: rows.every((r) => (r.discount ?? 0) <= 100) ? 'percent' : 'amount', guessed: true }
}

const TOTAL_LINE = /^(sous ?)?(totaux|total|totals|subtotal|net a payer|tva|remise|المجموع|الإجمالي)( |$)/
const amount = (text: string): number | null => {
  const n = parseNumber(text)
  return n !== null && n > 0 && n <= 10_000_000 ? Math.round(n * 100) / 100 : null
}
/** A price of one box keeps its 4 decimals. */
const unitPrice = (text: string): number | null => {
  const n = parseNumber(text)
  return n !== null && n > 0 && n <= 10_000_000 ? Math.round(n * 10000) / 10000 : null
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
  const discounts: string[] = []
  for (let i = headerRow + 1; i < table.rows.length; i++) {
    const row = table.rows[i]
    if (row.every((c) => cleanCell(c) === '')) continue
    let name = get(row, 'name')
    const number = parseNumber(get(row, 'quantity'))
    let quantity = number === null ? 0 : Math.round(number)
    let free = Math.max(0, Math.round(parseNumber(get(row, 'free')) ?? 0))
    const zero = (role: InvoiceRole) => parseNumber(get(row, role)) === 0
    // A line at price 0 (no amount either): its boxes are given.
    if (quantity > 0 && (zero('cost') || zero('costTotal')) && !unitPrice(get(row, 'cost')) && !amount(get(row, 'costTotal'))) {
      free += quantity
      quantity = 0
    }
    // No product, a total line, a title repeated, or nothing delivered.
    if (isNameless(name) || TOTAL_LINE.test(normalize(name)) || INDEX.get(normalize(name)) === 'name' || quantity < 0 || quantity + free < 1 || quantity + free > 100000) {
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
    const written = get(row, 'discount')
    const discount = amount(written.replace('%', ''))
    if (discount !== null) discounts.push(written)
    rows.push({
      line: i + 1,
      name: name.slice(0, 200),
      form: get(row, 'form').slice(0, 200),
      codes: kind === 'gtin' ? [code] : kind === 'cip7' ? cip7ToCip13(code) : [],
      quantity,
      free,
      supplierCode: (cleanCode(get(row, 'supplierCode')) || code).slice(0, 40),
      publicPrice: amount(get(row, 'publicPrice')),
      cost: unitPrice(get(row, 'cost')),
      costTotal: amount(get(row, 'costTotal')),
      sale: amount(get(row, 'sale')),
      saleTotal: amount(get(row, 'saleTotal')),
      expiry,
      lot: get(row, 'lot').slice(0, 40),
      discount,
    })
  }
  const found = discounts.length ? discountKindOf(cleanCell(table.rows[headerRow][columns.discount!]), discounts, rows) : null
  return { columns, rows, skipped, badDates, discountKind: found?.kind ?? null, discountGuessed: found?.guessed ?? false }
}

/**
 * What a row costs. With a price per box and a discount: price × quantity, the discount taken off. A total that agrees
 * neither with that nor with price × quantity is trusted as what is paid, without a discount. Without a price per box
 * the total is already net.
 */
export function rowCost(row: InvoiceRow, kind: 'percent' | 'amount' | null): { total: number | null; unit: number | null; discount: number | null } {
  if (row.discount === null || kind === null || row.cost === null) return { total: row.costTotal, unit: row.cost, discount: null }
  const gross = Math.round(row.cost * row.quantity * 100) / 100
  const net = kind === 'percent' ? gross * (1 - row.discount / 100) : gross - row.discount
  const possible = kind === 'percent' ? row.discount <= 100 : row.discount <= gross
  if (!possible || (row.costTotal !== null && !near(net, row.costTotal) && !near(gross, row.costTotal)))
    return { total: row.costTotal, unit: row.cost, discount: null }
  return { total: null, unit: row.cost, discount: row.discount }
}
