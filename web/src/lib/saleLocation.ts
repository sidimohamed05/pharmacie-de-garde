/*
 * « Sales inside the pharmacy only » (059). The same rule the database applies, checked on the device first
 * (and alone when there is no connection). Pure: tested with node --test.
 */

export type SaleLocationRule = {
  enabled: boolean
  radius_m: number
  lat: number | null
  lng: number | null
  /** Name of this device when a manager approved it: it sells without a position. */
  device: string | null
}

/** One reading of the position. `at`: when the fix was taken (ms). `mock`: a simulated position (Android app). */
export type SaleFix =
  | { ok: true; lat: number; lng: number; accuracy: number; at: number; mock: boolean }
  | { ok: false; reason: 'denied' | 'off' | 'timeout' | 'unavailable' }

/** What is sent with the sale. */
export type SalePosition = { lat: number; lng: number; accuracy: number; age_s: number; mock: boolean }

export type SaleProblem =
  | { kind: 'denied' | 'off' | 'unavailable' | 'mock' | 'inaccurate' }
  | { kind: 'outside'; distance: number }

/** A fix older than this is taken again at confirm time (the server refuses beyond 60 s). */
export const FIX_MAX_AGE_MS = 55_000

/** The position has to be checked for a sale from this device. */
export const needsPosition = (rule: SaleLocationRule | null | undefined): boolean => !!rule?.enabled && !rule.device

export function distanceMeters(lat1: number, lng1: number, lat2: number, lng2: number): number {
  const rad = Math.PI / 180
  const h =
    Math.sin(((lat2 - lat1) * rad) / 2) ** 2 +
    Math.cos(lat1 * rad) * Math.cos(lat2 * rad) * Math.sin(((lng2 - lng1) * rad) / 2) ** 2
  return 2 * 6_371_000 * Math.asin(Math.sqrt(h))
}

export function positionOf(fix: SaleFix, now: number): SalePosition | null {
  if (!fix.ok) return null
  return { lat: fix.lat, lng: fix.lng, accuracy: fix.accuracy, age_s: Math.max(0, Math.round((now - fix.at) / 1000)), mock: fix.mock }
}

/** Null: the sale may go ahead. */
export function saleProblem(rule: SaleLocationRule, fix: SaleFix): SaleProblem | null {
  if (!needsPosition(rule) || rule.lat === null || rule.lng === null) return null
  if (!fix.ok) return { kind: fix.reason === 'timeout' ? 'unavailable' : fix.reason }
  if (fix.mock) return { kind: 'mock' }
  if (fix.accuracy > rule.radius_m) return { kind: 'inaccurate' }
  const distance = Math.round(distanceMeters(rule.lat, rule.lng, fix.lat, fix.lng))
  return distance > rule.radius_m ? { kind: 'outside', distance } : null
}
