import { parseAmount } from '../../lib/amount.ts'
import { parseCost, parsePrice } from '../price.ts'

/*
 * The figures of a purchase invoice. A price is typed per box OR for the whole line; the other one follows.
 * The line keeps what was typed, so a total (1 000 for 3 boxes) stays exact when it is saved.
 */

export type Per = 'unit' | 'total'
export type Typed = { text: string; per: Per }

export const round2 = (n: number): number => Math.round((n + Number.EPSILON) * 100) / 100

export function parseQuantity(text: string): number | null {
  const n = Number(text.trim())
  return /^\d{1,6}$/.test(text.trim()) && n >= 1 && n <= 100000 ? n : null
}

/** What both fields show: the typed one as it is, the other worked out ('' when it cannot be). */
export function priceSides(quantity: number | null, typed: Typed): { unit: string; total: string } {
  const value = parseCost(typed.text)
  const other =
    value === null || quantity === null ? '' : String(round2(typed.per === 'unit' ? value * quantity : value / quantity))
  return typed.per === 'unit' ? { unit: typed.text, total: other } : { unit: other, total: typed.text }
}

/** Purchase price of the whole line, or null. */
export function costTotalOf(quantity: number | null, cost: Typed): number | null {
  const value = parseCost(cost.text)
  if (value === null || quantity === null) return null
  return cost.per === 'total' ? value : round2(value * quantity)
}

export type Discount = { kind: 'percent' | 'amount'; text: string }
export const noDiscount: Discount = { kind: 'percent', text: '' }

/**
 * The line's discount (« remise ») taken off `gross`, as the server does it: a percentage rounded to the cent, or an
 * amount for the whole line. `invalid`: typed but impossible (above 100 % or above the line).
 */
export function lineDiscount(gross: number | null, discount: Discount): { value: number | null; net: number | null; invalid: boolean } {
  const text = discount.text.trim()
  const value = text === '' ? 0 : parseAmount(text)
  if (value === null || (discount.kind === 'percent' && value > 100) || (discount.kind === 'amount' && gross !== null && value > gross))
    return { value: null, net: gross, invalid: true }
  if (gross === null || value === 0) return { value: value || null, net: gross, invalid: false }
  // In cents: 2809.40 at 5 % is exactly 140.47 off.
  const cents = Math.round(gross * 100)
  const off = discount.kind === 'amount' ? Math.round(value * 100) : Math.round((cents * Math.round(value * 100)) / 10_000)
  return { value, net: (cents - off) / 100, invalid: false }
}

/** Sale price of one box, or null. */
export function saleUnitOf(quantity: number | null, sale: Typed): number | null {
  if (sale.per === 'unit') return parsePrice(sale.text)
  const total = parseCost(sale.text)
  return total === null || quantity === null ? null : parsePrice(String(round2(total / quantity)))
}

export type Figures = { quantity: number; costTotal: number | null; saleUnit: number | null }

export type Totals = {
  boxes: number
  subtotal: number
  total: number
  sale: number
  /** Expected profit of the lines that have both prices, the discount shared by their value. */
  profit: number
  /** Lines without a purchase price or a sale price: not in the profit. */
  unpriced: number
}

export function invoiceTotals(lines: readonly Figures[], discount: number): Totals {
  const subtotal = round2(lines.reduce((sum, l) => sum + (l.costTotal ?? 0), 0))
  const total = round2(Math.max(0, subtotal - discount))
  const paidShare = subtotal > 0 ? total / subtotal : 1
  let sale = 0
  let profit = 0
  let unpriced = 0
  let boxes = 0
  for (const l of lines) {
    boxes += l.quantity
    const lineSale = l.saleUnit === null ? null : l.saleUnit * l.quantity
    sale += lineSale ?? 0
    if (lineSale === null || l.costTotal === null) unpriced++
    else profit += lineSale - l.costTotal * paidShare
  }
  return { boxes, subtotal, total, sale: round2(sale), profit: round2(profit), unpriced }
}
