// What the clock-in page does with a GPS answer (pure: tested with node --test).
import { distanceMeters, type LatLng } from '../lib/geo.ts'

export type PlaceRule = { demo: boolean; lat: number | null | undefined; lng: number | null | undefined; radius: number }
export type Fix = { ok: true; pos: LatLng } | { ok: false }

export type PositionVerdict =
  | { ok: true; pos: LatLng | null }
  | { ok: false; result: { result: 'location_required' } | { result: 'too_far'; distance_m: number; radius_m: number } }

/** Early hint only: the server computes the real distance. */
export function positionVerdict(fix: Fix, rule: PlaceRule): PositionVerdict {
  if (!fix.ok) return rule.demo ? { ok: true, pos: null } : { ok: false, result: { result: 'location_required' } }
  if (!rule.demo && rule.lat != null && rule.lng != null) {
    const d = Math.round(distanceMeters(fix.pos, { lat: rule.lat, lng: rule.lng }))
    if (d > rule.radius) return { ok: false, result: { result: 'too_far', distance_m: d, radius_m: rule.radius } }
  }
  return { ok: true, pos: fix.pos }
}
