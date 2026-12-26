/* Money arithmetic in cents: 0.1 + 0.2 must not become 0.30000000000000004. */
export const cents = (value: number): number => Math.round(value * 100)
export const fromCents = (value: number): number => value / 100
