// Pure logic for resolve-maps-link (no Deno APIs). Shared: the web app imports this same file to read
// long links in the browser (web/src/lib/mapsLink.ts); tests: resolve.test.ts (node --test).

export type Coordinates = { lat: number; lng: number; source: 'pin' | 'plus_code' | 'viewport' | 'query' }

// Strict allowlist (never an open proxy / SSRF): https only, and only
//   maps.app.goo.gl/…            (share button)
//   goo.gl/maps/…                (older short links)
//   [www.]google.<tld>/maps…     and maps.google.<tld>/…
// Only the goo.gl ones are ever fetched; a google.* link is read as it is.
const GOOGLE = /^(www\.)?google\.[a-z]{2,3}(\.[a-z]{2})?$/i
const MAPS_GOOGLE = /^maps\.google\.[a-z]{2,3}(\.[a-z]{2})?$/i
export const MAX_REDIRECTS = 5

// Short plus codes ("4259+FWC") are relative to a locality: Dawaï works in Nouakchott.
const NOUAKCHOTT = { lat: 18.0858, lng: -15.9785 }

export function isAllowedUrl(raw: string): boolean {
  let url: URL
  try {
    url = new URL(raw)
  } catch {
    return false
  }
  if (url.protocol !== 'https:' || url.username || url.password || url.port) return false
  const host = url.hostname.toLowerCase()
  if (host === 'maps.app.goo.gl') return url.pathname.length > 1
  if (host === 'goo.gl') return /^\/maps\/./.test(url.pathname)
  if (MAPS_GOOGLE.test(host)) return true
  if (GOOGLE.test(host)) return url.pathname === '/maps' || url.pathname.startsWith('/maps/')
  return false
}

/** A short link that only the server can open (redirect, blocked by CORS in a browser). */
export function isShortLink(raw: string): boolean {
  try {
    return isAllowedUrl(raw) && /(^|\.)goo\.gl$/i.test(new URL(raw).hostname)
  } catch {
    return false
  }
}

/** Follows short-link redirects (without fetching Google Maps pages) and returns the final URL. */
export async function expandUrl(raw: string, fetchImpl: typeof fetch = fetch): Promise<string> {
  let current = raw
  for (let hop = 0; hop < MAX_REDIRECTS; hop++) {
    const host = new URL(current).hostname
    // A full google.com/maps URL already carries what we can read.
    if (!/goo\.gl$/i.test(host)) return current
    const res = await fetchImpl(current, { method: 'GET', redirect: 'manual' })
    const location = res.headers.get('location')
    await res.body?.cancel()
    if (res.status < 300 || res.status >= 400 || !location) return current
    const next = new URL(location, current).toString()
    if (!isAllowedUrl(next)) throw new Error('redirect_not_allowed')
    current = next
  }
  return current
}

// ---------------------------------------------------------------------------
// Open Location Code (plus codes), per https://github.com/google/open-location-code
// ---------------------------------------------------------------------------
const ALPHABET = '23456789CFGHJMPQRVWX'
const SEPARATOR_POSITION = 8
const PAIR_LENGTH = 10
const GRID_COLUMNS = 4
const GRID_ROWS = 5

function decodeFull(code: string): { lat: number; lng: number } {
  const clean = code.replace('+', '').replace(/0+$/, '').toUpperCase()
  let lat = -90
  let lng = -180
  let res = 20
  let latRes = res
  let lngRes = res
  for (let i = 0; i < Math.min(clean.length, PAIR_LENGTH); i += 2) {
    lat += ALPHABET.indexOf(clean[i]) * res
    lng += ALPHABET.indexOf(clean[i + 1]) * res
    latRes = res
    lngRes = res
    res /= 20
  }
  for (let i = PAIR_LENGTH; i < clean.length; i++) {
    latRes /= GRID_ROWS
    lngRes /= GRID_COLUMNS
    const index = ALPHABET.indexOf(clean[i])
    lat += Math.floor(index / GRID_COLUMNS) * latRes
    lng += (index % GRID_COLUMNS) * lngRes
  }
  return { lat: lat + latRes / 2, lng: lng + lngRes / 2 }
}

function encodePrefix(lat: number, lng: number, length: number): string {
  let latVal = Math.min(Math.max(lat, -90), 90 - 1e-10) + 90
  let lngVal = (((lng + 180) % 360) + 360) % 360
  let res = 20
  let out = ''
  for (let i = 0; i < length; i += 2) {
    const dLat = Math.floor(latVal / res)
    const dLng = Math.floor(lngVal / res)
    latVal -= dLat * res
    lngVal -= dLng * res
    out += ALPHABET[dLat] + ALPHABET[dLng]
    res /= 20
  }
  return out
}

/** Decodes a full or short plus code; short codes are recovered near the reference point. */
export function decodePlusCode(code: string, ref = NOUAKCHOTT): { lat: number; lng: number } {
  const upper = code.toUpperCase()
  const sep = upper.indexOf('+')
  if (sep === SEPARATOR_POSITION) return decodeFull(upper)
  const padding = SEPARATOR_POSITION - sep
  const resolution = Math.pow(20, 2 - padding / 2)
  const half = resolution / 2
  const point = decodeFull(encodePrefix(ref.lat, ref.lng, padding) + upper)
  if (ref.lat + half < point.lat && point.lat - resolution >= -90) point.lat -= resolution
  else if (ref.lat - half > point.lat && point.lat + resolution <= 90) point.lat += resolution
  if (ref.lng + half < point.lng) point.lng -= resolution
  else if (ref.lng - half > point.lng) point.lng += resolution
  return point
}

// ---------------------------------------------------------------------------
// Coordinates from a Google Maps URL
// ---------------------------------------------------------------------------
const NUM = '(-?\\d{1,3}(?:\\.\\d+)?)'
const PLUS_CODE = new RegExp(`(?:^|[/\\s+,])([${ALPHABET}]{2,8}\\+[${ALPHABET}]{2,3})(?=$|[/\\s+,])`, 'i')

function valid(lat: number, lng: number): boolean {
  return Number.isFinite(lat) && Number.isFinite(lng) && Math.abs(lat) <= 90 && Math.abs(lng) <= 180
}

export function extractCoordinates(rawUrl: string): Coordinates | null {
  let text: string
  try {
    text = decodeURIComponent(rawUrl)
  } catch {
    text = rawUrl
  }

  // 1. Exact place pin: ...!3d18.0868!4d-15.9581
  const pin = text.match(new RegExp(`!3d${NUM}!4d${NUM}`))
  if (pin && valid(+pin[1], +pin[2])) return { lat: +pin[1], lng: +pin[2], source: 'pin' }

  // 2. Plus code in the place path: /place/4259+FWC+Pharmacie...
  const path = (() => {
    try {
      return decodeURIComponent(new URL(rawUrl).pathname)
    } catch {
      return text
    }
  })()
  const plus = path.match(PLUS_CODE)
  if (plus) {
    const sep = plus[1].indexOf('+')
    // Short codes need 2, 4 or 6 leading characters; full codes have 8.
    if ([2, 4, 6, 8].includes(sep)) {
      const p = decodePlusCode(plus[1])
      if (valid(p.lat, p.lng)) return { ...p, source: 'plus_code' }
    }
  }

  // 3. Coordinates in a query: ?q=18.08,-15.97 / query= / ll= / destination=
  const query = text.match(new RegExp(`[?&](?:q|query|ll|destination|center)=(?:loc:)?${NUM},\\s*${NUM}`))
  if (query && valid(+query[1], +query[2])) return { lat: +query[1], lng: +query[2], source: 'query' }

  // 4. Coordinates as the searched place (what the share button gives since 2026):
  //    /maps/search/18.053518,+-15.931543/…  or  /maps/place/18.05,-15.93/…
  const searched = path.match(new RegExp(`/(?:search|place)/${NUM},[\\s+]*${NUM}(?:/|$)`))
  if (searched && valid(+searched[1], +searched[2])) return { lat: +searched[1], lng: +searched[2], source: 'query' }

  // 5. Map viewport: /@18.08,-15.97,17z (centre of the map, less precise than a pin)
  const at = text.match(new RegExp(`@${NUM},${NUM}`))
  if (at && valid(+at[1], +at[2])) return { lat: +at[1], lng: +at[2], source: 'viewport' }

  // 6. Bare "lat,lng" pasted by hand.
  const bare = text.trim().match(new RegExp(`^${NUM},\\s*${NUM}$`))
  if (bare && valid(+bare[1], +bare[2])) return { lat: +bare[1], lng: +bare[2], source: 'query' }

  return null
}
