// resolve-maps-link: short Google Maps link (share button) -> { lat, lng }.
// Called by a signed-in pharmacist through supabase.functions.invoke.
// The caller is checked HERE, by Supabase Auth itself (GET /auth/v1/user with the request's token):
// works with the legacy HS256 secret and with the new ECC (P-256) signing keys alike, so the
// platform option « Verify JWT with legacy secret » can be off (it refuses ECC-signed tokens).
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

export type Env = { supabaseUrl?: string; anonKey?: string }

/**
 * The signed-in, non-anonymous account behind the request, or null. Asks Supabase Auth, which checks
 * the signature (any key), the expiry and that the account still exists. The publishable key alone,
 * an anonymous citizen, a forged or expired token: null.
 */
async function signedInUser(req: Request, env: Env, fetchImpl: typeof fetch): Promise<string | null> {
  const token = req.headers.get('authorization')?.replace(/^Bearer\s+/i, '').trim()
  // A token of a user has 3 parts; sb_publishable_… keys have none.
  if (!token || token.split('.').length !== 3 || !env.supabaseUrl) return null
  const apikey = req.headers.get('apikey') ?? env.anonKey
  if (!apikey) return null
  try {
    const res = await fetchImpl(`${env.supabaseUrl}/auth/v1/user`, { headers: { authorization: `Bearer ${token}`, apikey } })
    if (!res.ok) {
      await res.body?.cancel()
      return null
    }
    const user = (await res.json()) as { id?: string; is_anonymous?: boolean; role?: string }
    if (!user.id || user.is_anonymous || (user.role && user.role !== 'authenticated')) return null
    return user.id
  } catch {
    return null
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

export async function handle(req: Request, env: Env, fetchImpl: typeof fetch = fetch): Promise<Response> {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: CORS })
  if (req.method !== 'POST') return json({ error: 'method_not_allowed' }, 405)
  // Signed-in pharmacists only (not anonymous citizens): not an open URL resolver.
  const userId = await signedInUser(req, env, fetchImpl)
  if (!userId) return json({ error: 'sign_in_required' }, 401)
  if (tooMany(userId)) return json({ error: 'too_many_requests' }, 429)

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

// Deno (Supabase): serve. SUPABASE_URL and SUPABASE_ANON_KEY are given to every function by the platform.
// Under Node (local tests) the handler is imported, not served.
type DenoLike = { serve: (h: (req: Request) => Promise<Response>) => void; env: { get: (name: string) => string | undefined } }
const deno = (globalThis as { Deno?: DenoLike }).Deno
if (deno) {
  const env: Env = { supabaseUrl: deno.env.get('SUPABASE_URL'), anonKey: deno.env.get('SUPABASE_ANON_KEY') }
  deno.serve((req) => handle(req, env))
}
