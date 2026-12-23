/*
 * Sale price of a pharmacy (MRU, 027). Same rule as private.valid_sale_price:
 * more than 0, at most 1 000 000, at most 2 decimals.
 */
export const MAX_PRICE = 1_000_000

/** "150", "150.5", "150,50", "1 250", "١٥٠" → number; anything else → null. */
export function parsePrice(text: string): number | null {
  const s = text
    .replace(/[٠-٩]/g, (d) => String(d.charCodeAt(0) - 0x0660))
    .replace(/[۰-۹]/g, (d) => String(d.charCodeAt(0) - 0x06f0))
    .replace(/[\s\u00a0\u202f]/g, '')
    .replace('٫', '.')
    .replace(',', '.')
  if (!/^\d{1,7}(\.\d{1,2})?$/.test(s)) return null
  const n = Number(s)
  return n > 0 && n <= MAX_PRICE ? n : null
}

/** Keeps only what a price can hold while typing (digits, one separator, 2 decimals). */
export function priceDraft(text: string): string {
  const s = text
    .replace(/[٠-٩]/g, (d) => String(d.charCodeAt(0) - 0x0660))
    .replace(/[۰-۹]/g, (d) => String(d.charCodeAt(0) - 0x06f0))
    .replace(/[٫,]/g, '.')
    .replace(/[^\d.]/g, '')
  const [whole, ...rest] = s.split('.')
  return rest.length ? `${whole.slice(0, 7)}.${rest.join('').slice(0, 2)}` : whole.slice(0, 7)
}

/** A price as the field shows it first ("150", "150.5"). */
export const priceText = (price: number | null | undefined): string => (price ? String(price) : '')

/*
 * Purchase price of one box (036): more than 0, at most 10 000 000, at most 2 decimals
 * (private.valid_cost). The owner and the workers type it; only the owner sees profit.
 */
export const MAX_COST = 10_000_000

export function parseCost(text: string): number | null {
  const s = text
    .replace(/[٠-٩]/g, (d) => String(d.charCodeAt(0) - 0x0660))
    .replace(/[۰-۹]/g, (d) => String(d.charCodeAt(0) - 0x06f0))
    .replace(/[\s\u00a0\u202f]/g, '')
    .replace('٫', '.')
    .replace(',', '.')
  if (!/^\d{1,8}(\.\d{1,2})?$/.test(s)) return null
  const n = Number(s)
  return n > 0 && n <= MAX_COST ? n : null
}

/** Keeps only what a purchase price can hold while typing. */
export function costDraft(text: string): string {
  const s = priceDraft(text.replace(/[٠-٩]/g, (d) => String(d.charCodeAt(0) - 0x0660)))
  return s
}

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
