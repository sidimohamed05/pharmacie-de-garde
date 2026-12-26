import type { Purchase, PurchaseDraftLine, PurchaseLine } from '../../data'
import { suggestSalePrice, type PricingRules } from '../bgte/rule.ts'
import { costTotalOf, lineDiscount, noDiscount, parseQuantity, saleUnitOf, type Discount, type Figures, type Typed } from './calc.ts'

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
  /** true: the sale price is the margin rule's (or empty) and follows the purchase price. */
  saleAuto: boolean
  /** The expiry as being typed; null = show `expiry`. */
  expiryText: string | null
  /** Where the product came from (a reference list, another pharmacy's suggestion). Not saved. */
  note: string | null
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
    saleAuto: !product.price,
    expiryText: null,
    note: null,
    currentPrice: product.price ?? null,
  }
}

/** The line total the server keeps, shown as a price per box when that is exact to the cent. */
function costOf(gross: number | null, quantity: number): Typed {
  if (gross === null) return emptyPrice
  const cents = Math.round(gross * 100)
  return cents % quantity === 0 ? { text: String(cents / quantity / 100), per: 'unit' } : { text: String(gross), per: 'total' }
}

export function fromServer(l: PurchaseLine): EditLine {
  return {
    id: l.id,
    medicineId: l.medicine_id,
    name: l.name,
    form: l.form ?? '',
    barcode: l.barcode ?? '',
    quantity: String(l.quantity),
    cost: costOf(l.gross_total, l.quantity),
    discount: l.discount_kind && l.discount_value !== null ? { kind: l.discount_kind, text: String(l.discount_value) } : noDiscount,
    sale: l.sale_price === null ? emptyPrice : { text: String(l.sale_price), per: 'unit' },
    expiry: l.expires_on ?? '',
    lot: l.batch_no ?? '',
    saleAuto: l.sale_price === null,
    expiryText: null,
    note: null,
    currentPrice: l.current_price,
  }
}

export function figuresOf(line: EditLine): Figures {
  const quantity = parseQuantity(line.quantity)
  const { net } = lineDiscount(costTotalOf(quantity, line.cost), line.discount)
  return { quantity: quantity ?? 0, costTotal: net, saleUnit: saleUnitOf(quantity, line.sale) }
}

/** The margin rule's price of one box, from what the line really costs; null without a quantity or a price. */
export function ruleSaleOf(line: EditLine, rules: PricingRules): number | null {
  const { quantity, costTotal } = figuresOf(line)
  return quantity && costTotal !== null ? suggestSalePrice(Math.round((costTotal / quantity) * 100) / 100, rules) : null
}

/** After a change of quantity, price or discount: a sale price nobody typed follows. */
export function withRule(line: EditLine, rules: PricingRules): EditLine {
  if (!line.saleAuto) return line
  const sale = ruleSaleOf(line, rules)
  return { ...line, sale: sale === null ? emptyPrice : { text: String(sale), per: 'unit' } }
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
