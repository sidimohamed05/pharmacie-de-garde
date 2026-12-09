import { createClient, type SupabaseClient } from '@supabase/supabase-js'

const url = import.meta.env.VITE_SUPABASE_URL?.trim() ?? ''
const key = import.meta.env.VITE_SUPABASE_PUBLISHABLE_KEY?.trim() ?? ''

/** True if the key is a secret / service_role key, which must never reach the browser. */
function isSecretKey(value: string): boolean {
  if (value.startsWith('sb_secret_')) return true
  // Legacy JWT keys: refuse role = service_role.
  const payload = value.split('.')[1]
  if (!payload) return false
  try {
    const json = JSON.parse(atob(payload.replace(/-/g, '+').replace(/_/g, '/')))
    return json?.role === 'service_role'
  } catch {
    return false
  }
}

function checkConfig(): string | null {
  const missing = [
    !url && 'VITE_SUPABASE_URL',
    !key && 'VITE_SUPABASE_PUBLISHABLE_KEY',
  ].filter(Boolean)
  if (missing.length) {
    return `Missing ${missing.join(' and ')}. Copy .env.example to .env.local (or set them in Vercel) and restart.`
  }
  if (!/^https:\/\/[a-z0-9-]+\.supabase\.co\/?$/i.test(url) && !url.startsWith('http://localhost') && !url.startsWith('http://127.0.0.1')) {
    return `VITE_SUPABASE_URL looks wrong ("${url}"). Expected https://<project-ref>.supabase.co`
  }
  if (isSecretKey(key)) {
    return 'VITE_SUPABASE_PUBLISHABLE_KEY is a secret/service_role key. Use the publishable (sb_publishable_…) key only.'
  }
  return null
}

/** Human-readable configuration problem, or null when Supabase is configured. */
export const supabaseConfigError = checkConfig()
if (supabaseConfigError) console.error(`[supabase] ${supabaseConfigError}`)

export const SUPABASE_URL = url.replace(/\/$/, '')
export const SUPABASE_KEY = key

export const supabase: SupabaseClient = supabaseConfigError
  ? (new Proxy({} as SupabaseClient, {
      get() {
        throw new Error(`[supabase] ${supabaseConfigError}`)
      },
    }) as SupabaseClient)
  : createClient(SUPABASE_URL, SUPABASE_KEY)

export type ConnectionCheck =
  | { ok: true; ms: number; emailEnabled: boolean }
  | { ok: false; ms: number; status: number | null; message: string }

/**
 * Proves URL + key without any table: the Auth settings endpoint goes through the API gateway,
 * which answers 401 for a wrong key and fails to resolve for a wrong project URL.
 */
export async function checkConnection(): Promise<ConnectionCheck> {
  const start = performance.now()
  if (supabaseConfigError) return { ok: false, ms: 0, status: null, message: supabaseConfigError }
  try {
    const res = await fetch(`${SUPABASE_URL}/auth/v1/settings`, { headers: { apikey: SUPABASE_KEY } })
    const ms = performance.now() - start
    if (!res.ok) {
      const body = await res.text()
      return { ok: false, ms, status: res.status, message: body.slice(0, 200) || res.statusText }
    }
    const settings = (await res.json()) as { external?: { email?: boolean } }
    return { ok: true, ms, emailEnabled: Boolean(settings.external?.email) }
  } catch (error) {
    return { ok: false, ms: performance.now() - start, status: null, message: String(error) }
  }
}
