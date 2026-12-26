// lookup-product: a barcode nobody knows -> Open Beauty Facts (care products), by the exact number only.
// Called by a signed-in pharmacist after identify_barcode (058) said ask_external. The answer (found or not) is kept in
// private.external_products; the app reads it back with identify_barcode and adds nothing without a confirmation.
// Only the barcode leaves: no account, no pharmacy, a generic User-Agent. No search by name, ever.
//
// Given by the platform: SUPABASE_URL, SUPABASE_ANON_KEY, SUPABASE_SERVICE_ROLE_KEY.
// DAWAI_SECRET_KEY: only if the project turned off its legacy keys (an sb_secret_… key).

const CORS = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
  'Access-Control-Allow-Methods': 'POST, OPTIONS',
}

const SOURCE = 'https://world.openbeautyfacts.org/api/v2/product/'
const TIMEOUT_MS = 4000

function json(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), { status, headers: { ...CORS, 'Content-Type': 'application/json' } })
}

export type Env = { supabaseUrl?: string; anonKey?: string; serviceKey?: string }

/** The signed-in, non-anonymous account behind the request (asked to Supabase Auth), or null. */
async function signedInUser(req: Request, env: Env, fetchImpl: typeof fetch): Promise<string | null> {
  const token = req.headers.get('authorization')?.replace(/^Bearer\s+/i, '').trim()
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

// 60 codes per account per 10 minutes, in this instance's memory: enough to stop a loop.
const WINDOW_MS = 10 * 60 * 1000
const MAX_PER_WINDOW = 60
const recent = new Map<string, number[]>()

function tooMany(user: string): boolean {
  const now = Date.now()
  const times = (recent.get(user) ?? []).filter((t) => now - t < WINDOW_MS)
  const full = times.length >= MAX_PER_WINDOW
  if (!full) times.push(now)
  recent.set(user, times)
  if (recent.size > 10000) recent.clear()
  return full
}

/** A real article number (never a shop's internal code, prefix 2). */
export function isPublicCode(code: string): boolean {
  return /^([0-9]{8}|[0-9]{12,14})$/.test(code) && !(code.length === 13 && code.startsWith('2'))
}

export type Answer = { found: boolean; name: string | null; brand: string | null }

/** null = no usable answer (timeout, server error): nothing is remembered and the app goes on without it. */
export async function askSource(code: string, fetchImpl: typeof fetch = fetch): Promise<Answer | null> {
  try {
    const res = await fetchImpl(`${SOURCE}${code}.json?fields=product_name,brands`, {
      headers: { 'User-Agent': 'Dawai/1.0' },
      signal: AbortSignal.timeout(TIMEOUT_MS),
    })
    // « Product not found » comes as 404 with status 0.
    if (!res.ok && res.status !== 404) {
      await res.body?.cancel()
      return null
    }
    const body = (await res.json()) as { status?: number; code?: string; product?: { product_name?: string; brands?: string } }
    if (body.status === 0) return { found: false, name: null, brand: null }
    if (body.status !== 1) return null
    const name = (body.product?.product_name ?? '').replace(/\s+/g, ' ').trim().slice(0, 200)
    const brand = (body.product?.brands ?? '').split(',')[0].trim().slice(0, 100)
    return { found: name.length >= 2, name: name.length >= 2 ? name : null, brand: brand || null }
  } catch {
    return null
  }
}

async function store(env: Env, code: string, answer: Answer, fetchImpl: typeof fetch): Promise<boolean> {
  const key = env.serviceKey!
  // An sb_secret_ key goes in « apikey » only; a legacy service_role key is also the bearer token.
  const headers: Record<string, string> = { apikey: key, 'Content-Type': 'application/json' }
  if (key.split('.').length === 3) headers.authorization = `Bearer ${key}`
  const res = await fetchImpl(`${env.supabaseUrl}/rest/v1/rpc/store_external_product`, {
    method: 'POST',
    headers,
    body: JSON.stringify({ p_code: code, p_found: answer.found, p_name: answer.name, p_brand: answer.brand }),
  })
  await res.body?.cancel()
  return res.ok
}

export async function handle(req: Request, env: Env, fetchImpl: typeof fetch = fetch): Promise<Response> {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: CORS })
  if (req.method !== 'POST') return json({ error: 'method_not_allowed' }, 405)
  const userId = await signedInUser(req, env, fetchImpl)
  if (!userId) return json({ error: 'sign_in_required' }, 401)
  if (tooMany(userId)) return json({ error: 'too_many_requests' }, 429)

  let code: unknown
  try {
    code = (await req.json())?.code
  } catch {
    return json({ error: 'invalid_body' }, 400)
  }
  if (typeof code !== 'string' || !isPublicCode(code)) return json({ error: 'invalid_code' }, 400)

  const answer = await askSource(code, fetchImpl)
  if (!answer) return json({ found: false, unavailable: true })
  if (!env.serviceKey || !(await store(env, code, answer, fetchImpl))) {
    console.error('lookup-product: answer not stored')
    return json({ error: 'store_failed' }, 502)
  }
  return json({ found: answer.found })
}

type DenoLike = { serve: (h: (req: Request) => Promise<Response>) => void; env: { get: (name: string) => string | undefined } }
const deno = (globalThis as { Deno?: DenoLike }).Deno
if (deno) {
  const env: Env = {
    supabaseUrl: deno.env.get('SUPABASE_URL'),
    anonKey: deno.env.get('SUPABASE_ANON_KEY'),
    serviceKey: deno.env.get('DAWAI_SECRET_KEY') || deno.env.get('SUPABASE_SERVICE_ROLE_KEY'),
  }
  deno.serve((req) => handle(req, env))
}
