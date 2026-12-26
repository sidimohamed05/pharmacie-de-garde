import type { Purchase, PurchaseDraftLine, PurchaseLine } from '../../data'
import { costTotalOf, lineDiscount, noDiscount, parseQuantity, saleUnitOf, type Discount, type Figures, type Typed } from './calc'

/** A line of a draft as the editor holds it: the prices as they were typed (per box or for the line). */
export type EditLine = {
  id: string
  /** null: a new product, created when the invoice is approved. */
  medicineId: string | null
  name: string
  form: string
  barcode: string
  quantity: string
  /** The price on the paper, before the line's discount. */
  cost: Typed
  discount: Discount
  sale: Typed
  expiry: string
  lot: string
  /** The sale price the pharmacy has now, for information. */
  currentPrice: number | null
}

export const emptyPrice: Typed = { text: '', per: 'unit' }

export function newLine(product: { medicineId: string | null; name: string; form?: string | null; price?: number | null }): EditLine {
  return {
    id: crypto.randomUUID(),
    medicineId: product.medicineId,
    name: product.name,
    form: product.form ?? '',
    barcode: '',
    quantity: '',
    cost: emptyPrice,
    discount: noDiscount,
    sale: product.price ? { text: String(product.price), per: 'unit' } : emptyPrice,
    expiry: '',
    lot: '',
    currentPrice: product.price ?? null,
  }
}

export function fromServer(l: PurchaseLine): EditLine {
  return {
    id: l.id,
    medicineId: l.medicine_id,
    name: l.name,
    form: l.form ?? '',
    barcode: l.barcode ?? '',
    quantity: String(l.quantity),
    // The line total is what the server keeps.
    cost: l.gross_total === null ? emptyPrice : { text: String(l.gross_total), per: 'total' },
    discount: l.discount_kind && l.discount_value !== null ? { kind: l.discount_kind, text: String(l.discount_value) } : noDiscount,
    sale: l.sale_price === null ? emptyPrice : { text: String(l.sale_price), per: 'unit' },
    expiry: l.expires_on ?? '',
    lot: l.batch_no ?? '',
    currentPrice: l.current_price,
  }
}

export function figuresOf(line: EditLine): Figures {
  const quantity = parseQuantity(line.quantity)
  const { net } = lineDiscount(costTotalOf(quantity, line.cost), line.discount)
  return { quantity: quantity ?? 0, costTotal: net, saleUnit: saleUnitOf(quantity, line.sale) }
}

export function toServer(line: EditLine): PurchaseDraftLine {
  const f = figuresOf(line)
  const gross = costTotalOf(parseQuantity(line.quantity), line.cost)
  const { value } = lineDiscount(gross, line.discount)
  return {
    id: line.id,
    medicine_id: line.medicineId,
    new_name: line.medicineId ? null : line.name.trim(),
    new_form: line.medicineId ? null : line.form.trim() || null,
    barcode: line.barcode || null,
    quantity: f.quantity,
    cost_total: gross,
    discount_kind: value ? line.discount.kind : null,
    discount_value: value,
    sale_price: f.saleUnit,
    expires_on: line.expiry || null,
    batch_no: line.lot.trim() || null,
  }
}

export const linesOf = (purchase: Purchase): EditLine[] => purchase.lines.map(fromServer)
