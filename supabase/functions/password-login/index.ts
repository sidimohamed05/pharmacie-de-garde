// password-login: password sign-in behind a brute force guard (090_login_guard).
// Body { email, password } → { access_token, refresh_token }, or { login_error, retry_after? }.
// Deploy with « Verify JWT » OFF: the caller is not signed in yet.
// Given by the platform: SUPABASE_URL, SUPABASE_ANON_KEY, SUPABASE_SERVICE_ROLE_KEY.
// DAWAI_SECRET_KEY (optional, an sb_secret_… key, as for send-push): Auth then limits by the person's
// IP address instead of this function's (also needs « Enable IP address forwarding »).
//
// Limit: Supabase Auth's own sign-in address stays public, so a script can skip this function.
// That path is only held back by Auth's rate limits (and CAPTCHA, if turned on).

const CORS = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
  'Access-Control-Allow-Methods': 'POST, OPTIONS',
}

function json(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), { status, headers: { ...CORS, 'Content-Type': 'application/json' } })
}

export type Env = { supabaseUrl?: string; anonKey?: string; serviceKey?: string; secretKey?: string }

/** The address Supabase's gateway saw. cf-connecting-ip is written by the gateway itself. */
export function clientIp(req: Request): string {
  return req.headers.get('cf-connecting-ip')?.trim() || req.headers.get('x-forwarded-for')?.split(',')[0].trim() || 'unknown'
}

export async function handle(req: Request, env: Env, fetchImpl: typeof fetch = fetch): Promise<Response> {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: CORS })
  if (req.method !== 'POST') return json({ login_error: 'method_not_allowed' }, 405)

  let email: unknown
  let password: unknown
  try {
    ;({ email, password } = await req.json())
  } catch {
    return json({ login_error: 'validation_failed' }, 400)
  }
  if (typeof email !== 'string' || typeof password !== 'string' || !email.trim() || email.length > 320 || !password || password.length > 1000) {
    return json({ login_error: 'validation_failed' }, 400)
  }

  const { supabaseUrl, anonKey, serviceKey } = env
  // « guard_unavailable »: the app then signs in directly, so nobody is shut out by a missing setup.
  if (!supabaseUrl || !anonKey || !serviceKey) return json({ login_error: 'guard_unavailable' }, 503)

  const ip = clientIp(req)
  const guard = async (name: string): Promise<number> => {
    const headers: Record<string, string> = { apikey: serviceKey, 'Content-Type': 'application/json' }
    if (serviceKey.startsWith('eyJ')) headers.authorization = `Bearer ${serviceKey}` // sb_secret_… keys are not JWTs
    const res = await fetchImpl(`${supabaseUrl}/rest/v1/rpc/login_attempt_${name}`, {
      method: 'POST',
      headers,
      body: JSON.stringify({ p_email: email, p_ip: ip }),
    })
    const text = await res.text()
    if (!res.ok) throw new Error(`login_attempt_${name}: ${res.status} ${text.slice(0, 200)}`)
    return text ? Number(JSON.parse(text)) : 0
  }
  const locked = (seconds: number) => json({ login_error: 'login_locked', retry_after: seconds }, 429)

  try {
    const wait = await guard('begin')
    if (wait > 0) return locked(wait)
  } catch (error) {
    console.error('password-login', error instanceof Error ? error.message : error)
    return json({ login_error: 'guard_unavailable' }, 503)
  }

  const forward = env.secretKey?.startsWith('sb_secret_') && ip !== 'unknown'
  const headers: Record<string, string> = { apikey: forward ? env.secretKey! : anonKey, 'Content-Type': 'application/json' }
  if (forward) headers['Sb-Forwarded-For'] = ip

  let res: Response
  let body: { access_token?: string; refresh_token?: string; error_code?: string }
  try {
    res = await fetchImpl(`${supabaseUrl}/auth/v1/token?grant_type=password`, {
      method: 'POST',
      headers,
      body: JSON.stringify({ email, password }),
    })
    body = await res.json()
  } catch {
    await guard('cancelled').catch(() => {})
    return json({ login_error: 'guard_unavailable' }, 503)
  }

  try {
    if (res.ok && body.access_token && body.refresh_token) {
      await guard('succeeded')
      return json({ access_token: body.access_token, refresh_token: body.refresh_token })
    }
    if (body.error_code === 'invalid_credentials') {
      const wait = await guard('failed')
      return wait > 0 ? locked(wait) : json({ login_error: 'invalid_credentials' }, 400)
    }
    await guard('cancelled') // unconfirmed e-mail, Auth's own limit…: not a wrong password
  } catch (error) {
    // The count was already taken in « begin »; the person still gets Auth's answer.
    console.error('password-login', error instanceof Error ? error.message : error)
    if (res.ok && body.access_token && body.refresh_token) {
      return json({ access_token: body.access_token, refresh_token: body.refresh_token })
    }
  }
  return json({ login_error: body.error_code ?? 'unexpected_failure' }, res.ok ? 502 : res.status)
}

type DenoLike = { serve: (h: (req: Request) => Promise<Response>) => void; env: { get: (name: string) => string | undefined } }
const deno = (globalThis as { Deno?: DenoLike }).Deno
if (deno) {
  const env: Env = {
    supabaseUrl: deno.env.get('SUPABASE_URL'),
    anonKey: deno.env.get('SUPABASE_ANON_KEY'),
    serviceKey: deno.env.get('DAWAI_SECRET_KEY') || deno.env.get('SUPABASE_SERVICE_ROLE_KEY'),
    secretKey: deno.env.get('DAWAI_SECRET_KEY'),
  }
  deno.serve((req) => handle(req, env))
}
