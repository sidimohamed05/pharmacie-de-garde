/*
 * Margin rule (046, 061). Same calculation as private.suggest_sale_price (the server is the source of truth; this copy
 * only fills the form while the user types). Integer arithmetic: 200 × 1.15 is exactly 230, never 229.99999.
 */
export const ROUNDING_MODES = ['nearest', 'up5', 'up10', 'none'] as const
/** Nearest ouguiya, up to 5, up to 10, or to the cent. */
export type RoundingMode = (typeof ROUNDING_MODES)[number]

export type PricingRules = {
  /** Purchase price from which the high-price rate applies. */
  threshold: number
  /** % added below the threshold. */
  low_rate: number
  /** % added from the threshold on. */
  high_rate: number
  rounding_mode: RoundingMode
  default_threshold?: number
  default_low_rate?: number
  default_high_rate?: number
  default_rounding_mode?: RoundingMode
  /** The pharmacy has values of its own. */
  custom?: boolean
}

export const DEFAULT_RULES: PricingRules = {
  threshold: 200,
  low_rate: 25,
  high_rate: 15,
  rounding_mode: 'nearest',
}

const MAX_SALE = 1_000_000

/** Purchase price × (1 + rate), rounded; null when there is no usable purchase price. */
export function suggestSalePrice(purchase: number | null | undefined, rules: PricingRules = DEFAULT_RULES): number | null {
  if (purchase == null || !Number.isFinite(purchase) || purchase <= 0) return null
  const cents = Math.round(purchase * 100)
  const rate = purchase < rules.threshold ? rules.low_rate : rules.high_rate
  // cents × (100 + rate in hundredths) = price in millionths of an ouguiya: everything stays an integer.
  const scaled = cents * Math.round((100 + rate) * 100)
  const up = (step: number) => Math.ceil(scaled / (step * 1_000_000)) * step
  const price =
    rules.rounding_mode === 'up5'
      ? up(5)
      : rules.rounding_mode === 'up10'
        ? up(10)
        : rules.rounding_mode === 'none'
          ? Math.ceil(scaled / 10_000) / 100
          : // Half goes up; under half an ouguiya stays 1.
            Math.max(1, Math.floor((scaled + 500_000) / 1_000_000))
  return price > 0 && price <= MAX_SALE ? price : null
}

/** How a typed sale price compares with the rule: « equal », « above » (yellow warning) or « below ». */
export function compareToRule(sale: number, purchase: number, rules: PricingRules = DEFAULT_RULES): 'equal' | 'above' | 'below' | null {
  const rule = suggestSalePrice(purchase, rules)
  if (rule == null) return null
  return sale === rule ? 'equal' : sale > rule ? 'above' : 'below'
}
