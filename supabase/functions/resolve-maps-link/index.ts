// resolve-maps-link: Google Maps link (short or long) -> { lat, lng }.
// Called by a signed-in pharmacist through supabase.functions.invoke (verify_jwt = true).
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
 * Role of the caller's JWT. The platform (verify_jwt = true) has already checked its signature;
 * a request carrying only the publishable key arrives with role "anon".
 */
function callerRole(req: Request): string | null {
  const token = req.headers.get('authorization')?.replace(/^Bearer\s+/i, '')
  const payload = token?.split('.')[1]
  if (!payload) return null
  try {
    const json = atob(payload.replace(/-/g, '+').replace(/_/g, '/'))
    return (JSON.parse(json) as { role?: string }).role ?? null
  } catch {
    return null
  }
}

Deno.serve(async (req: Request) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: CORS })
  if (req.method !== 'POST') return json({ error: 'method_not_allowed' }, 405)
  // Signed-in pharmacists only: not an open URL resolver for anyone holding the public key.
  if (callerRole(req) !== 'authenticated') return json({ error: 'sign_in_required' }, 401)

  let url: unknown
  try {
    url = (await req.json())?.url
  } catch {
    return json({ error: 'invalid_body' }, 400)
  }
  if (typeof url !== 'string' || url.length > 2000) return json({ error: 'invalid_url' }, 400)

  const trimmed = url.trim()
  // A pasted "lat,lng" needs no network call.
  const direct = extractCoordinates(trimmed)
  if (direct && !/^https?:/i.test(trimmed)) return json({ ...direct, resolvedUrl: null })

  if (!isAllowedUrl(trimmed)) return json({ error: 'not_google_maps' }, 400)

  try {
    const finalUrl = await expandUrl(trimmed)
    const coords = extractCoordinates(finalUrl)
    if (!coords) return json({ error: 'no_coordinates' }, 422)
    return json({ ...coords, resolvedUrl: finalUrl })
  } catch (error) {
    console.error('resolve-maps-link', error)
    return json({ error: 'resolve_failed' }, 502)
  }
})
