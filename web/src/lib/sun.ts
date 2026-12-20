import type { LatLng } from './geo'

const RAD = Math.PI / 180
const DAY_MS = 86_400_000

/**
 * True between sunset and sunrise at `pos` (standard solar approximation, about 2 minutes).
 * Works in UTC, so the phone's time zone does not matter.
 */
export function isNight(now: number, pos: LatLng): boolean {
  const date = new Date(now)
  const midnight = Date.UTC(date.getUTCFullYear(), date.getUTCMonth(), date.getUTCDate())
  const dayOfYear = (midnight - Date.UTC(date.getUTCFullYear(), 0, 0)) / DAY_MS
  const b = (2 * Math.PI * (dayOfYear - 81)) / 364
  const equationOfTime = 9.87 * Math.sin(2 * b) - 7.53 * Math.cos(b) - 1.5 * Math.sin(b) // minutes
  const declination = 23.45 * RAD * Math.sin(b)
  const cosH =
    (Math.sin(-0.833 * RAD) - Math.sin(pos.lat * RAD) * Math.sin(declination)) / (Math.cos(pos.lat * RAD) * Math.cos(declination))
  const halfDay = Math.acos(Math.min(1, Math.max(-1, cosH))) / RAD / 15 // hours from solar noon
  const solarNoon = 12 - pos.lng / 15 - equationOfTime / 60
  const hour = (now - midnight) / 3_600_000
  return hour < solarNoon - halfDay || hour > solarNoon + halfDay
}
