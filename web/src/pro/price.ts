import { amountDraft, parseAmount } from '../lib/amount.ts'
/*
 * Sale price of a pharmacy (MRU, 027). Same rule as private.valid_sale_price:
 * more than 0, at most 1 000 000, at most 2 decimals.
 */
export const MAX_PRICE = 1_000_000

/** "150", "150,50", "1 250", "10.000" (ten thousand), "١٥٠" → number; anything else → null. */
export function parsePrice(text: string): number | null {
  const n = parseAmount(text)
  return n !== null && n > 0 && n <= MAX_PRICE ? n : null
}

/** Keeps only what a price can hold while typing. */
export const priceDraft = amountDraft

/** A price as the field shows it first ("150", "150.5"). */
export const priceText = (price: number | null | undefined): string => (price ? String(price) : '')

/*
 * Purchase price of one box (036): more than 0, at most 10 000 000, at most 2 decimals
 * (private.valid_cost). The owner and the workers type it; only the owner sees profit.
 */
export const MAX_COST = 10_000_000

export function parseCost(text: string): number | null {
  const n = parseAmount(text)
  return n !== null && n > 0 && n <= MAX_COST ? n : null
}

/** Keeps only what a purchase price can hold while typing. */
export const costDraft = amountDraft

/** Profit over the purchase price, in % with one decimal: (sale − cost) / cost. */
export function markupPercent(sale: number, cost: number): number {
  return Math.round(((sale - cost) / cost) * 1000) / 10
}

/** The purchase price that gives this markup on the sale price (2 decimals), or null if it is not a valid price. */
export function costFromMarkup(sale: number, percent: number): number | null {
  const cost = Math.round((sale / (1 + percent / 100)) * 100) / 100
  return cost > 0 && cost <= MAX_COST ? cost : null
}

/** '' (not given) or a valid purchase price: the forms keep their button disabled otherwise. */
export const costOk = (cost: string): boolean => cost.trim() === '' || parseCost(cost) !== null
