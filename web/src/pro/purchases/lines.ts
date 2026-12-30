import type { Purchase, PurchaseDraftLine, PurchaseLine } from '../../data'
import { suggestSalePrice, type PricingRules } from '../bgte/rule.ts'
import { parseAmount } from '../../lib/amount.ts'
import { parsePrice } from '../price.ts'
import { costTotalOf, lineDiscount, noDiscount, parseFree, parsePaid, round2, saleUnitOf, type Discount, type Figures, type Typed } from './calc.ts'

/** A line of a draft as the editor holds it: the prices as they were typed (per box or for the line). */
export type EditLine = {
  id: string
  /** null: a new product, created when the invoice is approved. */
  medicineId: string | null
  name: string
  form: string
  /** Active substance of a new product; unused once the line has a medicine. */
  dci: string
  barcode: string
  /** The boxes paid for. */
  quantity: string
  /** Boxes given free on top. */
  free: string
  /** The supplier's own code of the medicine. */
  supplierCode: string
  /** The supplier's suggested public price (PVP) of one box. */
  publicPrice: string
  /** The price on the paper, before the line's discount. */
  cost: Typed
  discount: Discount
  sale: Typed
  expiry: string
  lot: string
  /** true: nobody typed the sale price; it is the margin rule's once there is a purchase price, else the current one. */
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
    dci: '',
    barcode: '',
    quantity: '',
    free: '',
    supplierCode: '',
    publicPrice: '',
    cost: emptyPrice,
    discount: noDiscount,
    sale: product.price ? { text: String(product.price), per: 'unit' } : emptyPrice,
    expiry: '',
    lot: '',
    saleAuto: true,
    expiryText: null,
    note: null,
    currentPrice: product.price ?? null,
  }
}

/** The line total the server keeps, shown as a price per box when that is exact to the cent. */
function costOf(gross: number | null, quantity: number): Typed {
  if (gross === null || quantity === 0) return emptyPrice
  const cents = Math.round(gross * 100)
  return cents % quantity === 0 ? { text: String(cents / quantity / 100), per: 'unit' } : { text: String(gross), per: 'total' }
}

export function fromServer(l: PurchaseLine): EditLine {
  return {
    id: l.id,
    medicineId: l.medicine_id,
    name: l.name,
    form: l.form ?? '',
    dci: l.dci ?? '',
    barcode: l.barcode ?? '',
    quantity: String(l.quantity - (l.free_quantity ?? 0)),
    free: l.free_quantity ? String(l.free_quantity) : '',
    supplierCode: l.supplier_code ?? '',
    publicPrice: l.public_price ? String(l.public_price) : '',
    cost: costOf(l.gross_total, l.quantity - (l.free_quantity ?? 0)),
    discount: l.discount_kind && l.discount_value !== null ? { kind: l.discount_kind, text: String(l.discount_value) } : noDiscount,
    sale: l.sale_price === null ? emptyPrice : { text: String(l.sale_price), per: 'unit' },
    expiry: l.expires_on ?? '',
    lot: l.batch_no ?? '',
    saleAuto: l.sale_price === null || l.sale_price === l.current_price,
    expiryText: null,
    note: null,
    currentPrice: l.current_price,
  }
}

/**
 * Paid and free boxes of a line; `boxes` (what enters the stock) is null until the paid quantity is readable. A price or
 * an amount of 0 means the boxes are given.
 */
export function boxesOf(line: EditLine): { paid: number | null; free: number; boxes: number | null } {
  const free = parseFree(line.free)
  const paid = parsePaid(line.quantity, free)
  const boxes = paid === null ? null : paid + (free ?? 0)
  if (boxes !== null && parseAmount(line.cost.text) === 0) return { paid: 0, free: boxes, boxes }
  return { paid, free: free ?? 0, boxes }
}

/** What the paper asks for the line, before its discount. */
export const grossOf = (line: EditLine): number | null => costTotalOf(boxesOf(line).paid, line.cost)

/** Free boxes count in the boxes, so the cost of one box is the amount over paid + free. */
export function figuresOf(line: EditLine): Figures {
  const { boxes } = boxesOf(line)
  const { net } = lineDiscount(grossOf(line), line.discount)
  return { quantity: boxes ?? 0, costTotal: net, saleUnit: saleUnitOf(boxes, line.sale) }
}

/** The margin rule's price of one box, from what the line really costs; null without a quantity or a price. */
export function ruleSaleOf(line: EditLine, rules: PricingRules): number | null {
  const { quantity, costTotal } = figuresOf(line)
  return quantity && costTotal ? suggestSalePrice(round2(costTotal / quantity), rules) : null
}

/** After a change of quantity, price or discount: a sale price nobody typed follows. */
export function withRule(line: EditLine, rules: PricingRules): EditLine {
  if (!line.saleAuto) return line
  const sale = ruleSaleOf(line, rules)
  const next = sale ?? line.currentPrice
  return { ...line, sale: next === null ? emptyPrice : { text: String(next), per: 'unit' } }
}

export function toServer(line: EditLine): PurchaseDraftLine {
  const f = figuresOf(line)
  const gross = grossOf(line)
  const { value } = lineDiscount(gross, line.discount)
  return {
    id: line.id,
    medicine_id: line.medicineId,
    new_name: line.medicineId ? null : line.name.trim(),
    new_form: line.medicineId ? null : line.form.trim() || null,
    new_dci: line.medicineId ? null : line.dci.trim() || null,
    barcode: line.barcode || null,
    quantity: f.quantity,
    free_quantity: boxesOf(line).free,
    supplier_code: line.supplierCode.trim() || null,
    public_price: parsePrice(line.publicPrice),
    cost_total: gross,
    discount_kind: value ? line.discount.kind : null,
    discount_value: value,
    sale_price: f.saleUnit,
    expires_on: line.expiry || null,
    batch_no: line.lot.trim() || null,
  }
}

/**
 * A line without a purchase price, as it is sent to be approved: cost 0. The server then records no unit cost for these
 * boxes and adds nothing to the invoice. A draft keeps the price empty.
 */
export const withoutCost = (line: PurchaseDraftLine): PurchaseDraftLine =>
  line.cost_total === null ? { ...line, cost_total: 0, discount_kind: null, discount_value: null } : line

export const linesOf = (purchase: Purchase): EditLine[] => purchase.lines.map(fromServer)

const lotKey = (line: EditLine) => line.lot.replace(/\s+/g, '').toUpperCase()
const productKey = (line: EditLine) => line.medicineId ?? `new:${line.name.replace(/\s+/g, ' ').trim().toUpperCase()}`
const freeOnly = (line: EditLine) => boxesOf(line).paid === 0

/**
 * Two lines of the same medicine and batch are one: a supplier often writes the free boxes on their own line at price 0.
 * Without a batch number, only such a free line joins another. A line that cannot be read yet is left as it is.
 */
function sameBoxes(a: EditLine, b: EditLine): boolean {
  if (boxesOf(a).boxes === null || boxesOf(b).boxes === null || productKey(a) !== productKey(b)) return false
  if (lotKey(a) !== lotKey(b) || (a.expiry && b.expiry && a.expiry !== b.expiry)) return false
  if (freeOnly(a) || freeOnly(b)) return true
  // A paid line with no price yet must not take the other's total for both.
  return !!lotKey(a) && (grossOf(a) === null) === (grossOf(b) === null)
}

function join(a: EditLine, b: EditLine): EditLine {
  // The paid line says the price; `first` keeps its place on the paper.
  const [main, other] = freeOnly(a) && !freeOnly(b) ? [b, a] : [a, b]
  const x = boxesOf(main)
  const y = boxesOf(other)
  const paid = (x.paid ?? 0) + (y.paid ?? 0)
  const free = x.free + y.free
  const gross = freeOnly(other) ? grossOf(main) : grossOf(main) === null ? null : round2(grossOf(main)! + (grossOf(other) ?? 0))
  let discount = main.discount
  if (!freeOnly(other) && !(main.discount.kind === 'percent' && other.discount.kind === 'percent' && main.discount.text === other.discount.text)) {
    const off = (line: EditLine) => {
      const g = grossOf(line)
      return g === null ? 0 : g - (lineDiscount(g, line.discount).net ?? g)
    }
    const total = round2(off(main) + off(other))
    discount = total ? { kind: 'amount', text: String(total) } : noDiscount
  }
  const unit = main.cost.per === 'unit' && (freeOnly(other) || (other.cost.per === 'unit' && other.cost.text === main.cost.text))
  return {
    ...main,
    id: a.id,
    quantity: String(paid),
    free: free ? String(free) : '',
    cost: unit ? main.cost : gross === null || paid === 0 ? emptyPrice : { text: String(gross), per: 'total' },
    discount,
    sale: main.sale.text ? main.sale : other.sale,
    saleAuto: main.sale.text ? main.saleAuto : other.saleAuto,
    expiry: main.expiry || other.expiry,
    expiryText: null,
    barcode: main.barcode || other.barcode,
    dci: main.dci || other.dci,
    supplierCode: main.supplierCode || other.supplierCode,
    publicPrice: main.publicPrice || other.publicPrice,
  }
}

export function mergeLines(lines: readonly EditLine[]): { lines: EditLine[]; merged: number } {
  const out: EditLine[] = []
  for (const line of lines) {
    const at = out.findIndex((other) => sameBoxes(other, line))
    if (at === -1) out.push(line)
    else out[at] = join(out[at], line)
  }
  return { lines: out, merged: lines.length - out.length }
}
