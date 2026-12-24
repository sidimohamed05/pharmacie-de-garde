/*
 * Margin rule (046). Same calculation as private.suggest_sale_price (the server is the source of truth; this copy
 * only fills the form while the user types). Integer arithmetic: 2000 × 1.15 is exactly 2300, never 2299.99999.
 */
export type PricingRules = {
  /** Purchase price from which the high-price rate applies. */
  threshold: number
  /** % added below the threshold. */
  low_rate: number
  /** % added from the threshold on. */
  high_rate: number
  /** The sale price is rounded UP to a multiple of this (0 = to the cent). */
  rounding: number
  default_low_rate?: number
  default_high_rate?: number
  /** The pharmacy has its own rates. */
  custom?: boolean
}

export const DEFAULT_RULES: PricingRules = {
  threshold: 2000,
  low_rate: 25,
  high_rate: 15,
  rounding: 5,
}

const MAX_SALE = 1_000_000

/** Purchase price × (1 + rate), rounded up to the step; null when there is no usable purchase price. */
export function suggestSalePrice(purchase: number | null | undefined, rules: PricingRules = DEFAULT_RULES): number | null {
  if (purchase == null || !Number.isFinite(purchase) || purchase <= 0) return null
  const cents = Math.round(purchase * 100)
  const rate = purchase < rules.threshold ? rules.low_rate : rules.high_rate
  // cents × (100 + rate in hundredths) = value × 10 000 × 100: everything stays an integer.
  const scaled = cents * Math.round((100 + rate) * 100)
  const stepCents = Math.round(rules.rounding * 100)
  const denominator = stepCents > 0 ? stepCents * 10_000 : 10_000
  const units = Math.ceil(scaled / denominator)
  const price = stepCents > 0 ? (units * stepCents) / 100 : units / 100
  return price > 0 && price <= MAX_SALE ? price : null
}

/** How a typed sale price compares with the rule: « equal », « above » (yellow warning) or « below ». */
export function compareToRule(sale: number, purchase: number, rules: PricingRules = DEFAULT_RULES): 'equal' | 'above' | 'below' | null {
  const rule = suggestSalePrice(purchase, rules)
  if (rule == null) return null
  return sale === rule ? 'equal' : sale > rule ? 'above' : 'below'
}
