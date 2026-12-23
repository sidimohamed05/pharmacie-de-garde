import { normalizeBarcode } from '../../sell/scan'
import { cip7to13, isCipTitle, signatureOf, type Analysis } from './analyze'
import { nouakchottToday } from '../../lib/days'
import { parseExpiry } from '../../lib/expiry'
import { isGtin, latinDigits, normalize, parsePriceCell, parseQuantity, plainNumber } from './text'
import type { Role, Table } from './types'

export type RowWarning = 'barcodeIgnored' | 'negative' | 'expiryIgnored' | 'expiryPast'

export type FileRow = {
  /** Line number in the file (1-based, as Excel shows it). */
  line: number
  name: string
  dci: string
  /** Form and strength. */
  form: string
  barcode: string
  /** Null when the cell is empty or not a quantity. */
  quantity: number | null
  /** Sale price (MRU) from the file; null when there is no price column or the cell is not a price. */
  price: number | null
  /** Purchase price of one box (MRU, 036) from the file; null when there is no such column or the cell is not a price. */
  cost: number | null
  /** Expiry date (YYYY-MM-DD) from the file; null when there is no such column, or the cell is empty or unreadable. */
  expiry: string | null
  /** What was in the file. */
  quantityText: string
  barcodeText: string
  expiryText: string
  warnings: RowWarning[]
}

const TOTAL = /^(sous ?)?(totaux|total|totals|subtotal|(ال)?مجموع|(ال)?اجمالي)( |$)/

/** Data lines of the table. `ignored` = titles, totals, family names and repeated headers left out. */
export function toFileRows(table: Table, { headerRow, start, columns }: Analysis): { rows: FileRow[]; ignored: number } {
  const header = headerRow >= 0 ? table.rows[headerRow] : undefined
  const headerSignature = signatureOf(header)
  const cip = columns.barcode !== undefined && isCipTitle(header?.[columns.barcode] ?? '')
  const rows: FileRow[] = []
  let ignored = 0

  table.rows.slice(start).forEach((cells, offset) => {
    if (cells.every((c) => c === '')) return
    const get = (role: Role) => (columns[role] === undefined ? '' : (cells[columns[role]] ?? ''))
    const name = get('name')
    const quantityText = get('quantity')
    const barcodeText = get('barcode')
    const filled = cells.filter(Boolean).length
    const isSection = filled === 1 && !quantityText // "ANTIBIOTIQUES", "Page 2"
    if (isSection || TOTAL.test(normalize(name || cells.find(Boolean) || '')) || (headerSignature && signatureOf(cells) === headerSignature)) {
      ignored += 1
      return
    }

    const warnings: RowWarning[] = []
    let barcode = normalizeBarcode(plainNumber(latinDigits(barcodeText)).replace(/[.\-\s]/g, ''))
    if (cip && /^\d{7}$/.test(barcode)) barcode = cip7to13(barcode)
    if (barcode && !isGtin(barcode)) {
      // An internal code, or a number Excel has rounded: the name is used instead.
      barcode = ''
      warnings.push('barcodeIgnored')
    }
    const quantity = parseQuantity(quantityText)
    if (quantity?.negative) warnings.push('negative')

    const expiryText = get('expiry').trim()
    const expiry = expiryText ? parseExpiry(expiryText) : null
    if (expiryText && !expiry) warnings.push('expiryIgnored')
    // A date already passed is applied as it is (the boxes are recorded as expired, never sold): the owner is told first.
    if (expiry && expiry < nouakchottToday()) warnings.push('expiryPast')

    const form = get('form')
    const dosage = get('dosage')
    rows.push({
      line: start + offset + 1,
      name,
      dci: get('dci'),
      form: dosage && !normalize(form).includes(normalize(dosage)) ? `${form} ${dosage}`.trim() : form,
      barcode,
      quantity: quantity?.value ?? null,
      price: parsePriceCell(get('price')),
      cost: parsePriceCell(get('cost')),
      expiry,
      quantityText,
      barcodeText,
      expiryText,
      warnings,
    })
  })
  return { rows, ignored }
}
