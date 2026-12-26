import type { Purchase, PurchaseDraftLine, PurchaseLine } from '../../data'
import { costTotalOf, parseQuantity, saleUnitOf, type Figures, type Typed } from './calc'

/** A line of a draft as the editor holds it: the prices as they were typed (per box or for the line). */
export type EditLine = {
  id: string
  /** null: a new product, created when the invoice is approved. */
  medicineId: string | null
  name: string
  form: string
  barcode: string
  quantity: string
  cost: Typed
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
    cost: l.cost_total === null ? emptyPrice : { text: String(l.cost_total), per: 'total' },
    sale: l.sale_price === null ? emptyPrice : { text: String(l.sale_price), per: 'unit' },
    expiry: l.expires_on ?? '',
    lot: l.batch_no ?? '',
    currentPrice: l.current_price,
  }
}

export function figuresOf(line: EditLine): Figures {
  const quantity = parseQuantity(line.quantity)
  return { quantity: quantity ?? 0, costTotal: costTotalOf(quantity, line.cost), saleUnit: saleUnitOf(quantity, line.sale) }
}

export function toServer(line: EditLine): PurchaseDraftLine {
  const f = figuresOf(line)
  return {
    id: line.id,
    medicine_id: line.medicineId,
    new_name: line.medicineId ? null : line.name.trim(),
    new_form: line.medicineId ? null : line.form.trim() || null,
    barcode: line.barcode || null,
    quantity: f.quantity,
    cost_total: f.costTotal,
    sale_price: f.saleUnit,
    expires_on: line.expiry || null,
    batch_no: line.lot.trim() || null,
  }
}

export const linesOf = (purchase: Purchase): EditLine[] => purchase.lines.map(fromServer)
