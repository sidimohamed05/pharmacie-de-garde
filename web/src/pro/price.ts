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
