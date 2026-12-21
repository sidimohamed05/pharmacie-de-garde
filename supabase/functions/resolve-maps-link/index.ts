// resolve-maps-link: short Google Maps link (share button) -> { lat, lng }.
// Called by a signed-in pharmacist through supabase.functions.invoke (verify_jwt = true).
// Long links are read in the browser with the same code (resolve.ts); this only adds what a browser
// cannot do: follow the goo.gl redirect (CORS).
import { expandUrl, extractCoordinates, isAllowedUrl } from './resolve.ts'

const CORS = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
  'Access-Control-Allow-Methods': 'POST, OPTIONS',
}

function json(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), { status, headers: { ...CORS, 'Content-Type': 'application/json' } })
}

/**
 * Claims of the caller's JWT. The platform (verify_jwt = true) has already checked its signature;
 * a request carrying only the publishable key arrives with role "anon".
 */
function caller(req: Request): { role?: string; sub?: string; is_anonymous?: boolean } {
  const token = req.headers.get('authorization')?.replace(/^Bearer\s+/i, '')
  const payload = token?.split('.')[1]
  if (!payload) return {}
  try {
    return JSON.parse(atob(payload.replace(/-/g, '+').replace(/_/g, '/')))
  } catch {
    return {}
  }
}

// Simple limit per account: 20 links per 10 minutes. Kept in this instance's memory only (an
// instance serves many calls; a restart forgets it): enough to stop a loop or a script, not a fortress.
const WINDOW_MS = 10 * 60 * 1000
const MAX_PER_WINDOW = 20
const recent = new Map<string, number[]>()

function tooMany(user: string): boolean {
  const now = Date.now()
  const times = (recent.get(user) ?? []).filter((t) => now - t < WINDOW_MS)
  if (times.length >= MAX_PER_WINDOW) {
    recent.set(user, times)
    return true
  }
  times.push(now)
  recent.set(user, times)
  if (recent.size > 10000) recent.clear() // never grows without end
  return false
}

export async function handle(req: Request, fetchImpl: typeof fetch = fetch): Promise<Response> {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: CORS })
  if (req.method !== 'POST') return json({ error: 'method_not_allowed' }, 405)
  // Signed-in pharmacists only (not anonymous citizens): not an open URL resolver.
  const who = caller(req)
  if (who.role !== 'authenticated' || who.is_anonymous || !who.sub) return json({ error: 'sign_in_required' }, 401)
  if (tooMany(who.sub)) return json({ error: 'too_many_requests' }, 429)

  let url: unknown
  try {
    url = (await req.json())?.url
  } catch {
    return json({ error: 'invalid_body' }, 400)
  }
  if (typeof url !== 'string' || url.length > 2000) return json({ error: 'invalid_url' }, 400)

  const trimmed = url.trim()
  if (!isAllowedUrl(trimmed)) return json({ error: 'not_google_maps' }, 400)

  try {
    const coords = extractCoordinates(await expandUrl(trimmed, fetchImpl))
    if (!coords) return json({ error: 'no_coordinates' }, 422)
    return json({ lat: coords.lat, lng: coords.lng })
  } catch (error) {
    console.error('resolve-maps-link', error instanceof Error ? error.message : error)
    return json({ error: 'resolve_failed' }, 502)
  }
}

// Deno (Supabase): serve. Under Node (local tests) the handler is imported, not served.
const deno = (globalThis as { Deno?: { serve: (h: (req: Request) => Promise<Response>) => void } }).Deno
if (deno) deno.serve((req) => handle(req))
