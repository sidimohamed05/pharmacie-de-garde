// send-push: sends the notifications queued in public.push_outbox (032) to the Android app (FCM).
// Called by a Database Webhook (dashboard) on each insert into push_outbox, with the header
// x-dawai-push-secret. It never trusts the webhook's body: it takes the waiting rows itself
// (public.push_claim, service role) and reports them (public.push_done). Called twice, it sends once.
// Deploy with « Verify JWT » off: the secret header is the proof. See docs/PUSH.md.
//
// Secrets (Supabase → Edge Functions → Secrets), never in the code:
//   FCM_SERVICE_ACCOUNT   the whole JSON file of the Firebase service account
//   PUSH_WEBHOOK_SECRET   a long random text, the same as in the webhook header
//   DAWAI_SECRET_KEY      optional, only if the legacy service_role key is turned off
// Given by the platform: SUPABASE_URL, SUPABASE_SERVICE_ROLE_KEY.
import { accessToken, parseServiceAccount, sendToDevice, type ServiceAccount } from './fcm.ts'
import { buildMessage, KINDS, type Kind } from './messages.ts'

export type Env = { supabaseUrl?: string; serviceKey?: string; serviceAccount?: string; webhookSecret?: string }

type Item = { id: number; kind: string; args: Record<string, unknown>; devices: { token: string; lang: string }[] }

const BATCH = 50
const MAX_BATCHES = 4 // at most 200 notifications per call; the rest waits for the next insert

function json(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), { status, headers: { 'Content-Type': 'application/json' } })
}

/** Same length and every byte compared: the time taken says nothing about the secret. */
function sameSecret(given: string | null, expected: string): boolean {
  if (!given) return false
  const a = new TextEncoder().encode(given)
  const b = new TextEncoder().encode(expected)
  let diff = a.length ^ b.length
  for (let i = 0; i < Math.max(a.length, b.length); i++) diff |= (a[i] ?? 0) ^ (b[i] ?? 0)
  return diff === 0
}

async function rpc<T>(env: Env, name: string, args: unknown, fetchImpl: typeof fetch): Promise<T> {
  const key = env.serviceKey ?? ''
  const res = await fetchImpl(`${env.supabaseUrl}/rest/v1/rpc/${name}`, {
    method: 'POST',
    headers: {
      apikey: key,
      // Legacy service_role key (a JWT) also as bearer; a new secret key (sb_secret_…) goes in apikey only.
      ...(key.split('.').length === 3 ? { authorization: `Bearer ${key}` } : {}),
      'content-type': 'application/json',
    },
    body: JSON.stringify(args),
  })
  if (!res.ok) throw new Error(`rpc_${name}_${res.status}`)
  const text = await res.text() // push_done returns nothing (204)
  return (text ? JSON.parse(text) : null) as T
}

async function sendItem(account: ServiceAccount, token: string, item: Item, dead: string[], fetchImpl: typeof fetch) {
  if (!KINDS.includes(item.kind as Kind)) return { id: item.id, ok: false, error: 'unknown_kind' }
  let delivered = 0
  let error: string | null = null
  for (const device of item.devices) {
    const message = buildMessage(item.kind as Kind, device.lang, item.args ?? {})
    const result = await sendToDevice(account, token, device.token, message, { kind: item.kind }, fetchImpl)
    if (result === 'sent') delivered++
    else if (result === 'dead') dead.push(device.token)
    else error = result.error
  }
  // Delivered to one device, or no device left to try: done. Only a passing error is tried again.
  return delivered > 0 || error === null ? { id: item.id, ok: true } : { id: item.id, ok: false, error }
}

export async function handle(req: Request, env: Env, fetchImpl: typeof fetch = fetch): Promise<Response> {
  if (req.method !== 'POST') return json({ error: 'method_not_allowed' }, 405)
  if (!env.webhookSecret || !env.supabaseUrl || !env.serviceKey) return json({ error: 'not_configured' }, 503)
  if (!sameSecret(req.headers.get('x-dawai-push-secret'), env.webhookSecret)) return json({ error: 'forbidden' }, 403)
  await req.body?.cancel() // the body is not used
  const account = parseServiceAccount(env.serviceAccount)
  if (!account) return json({ error: 'fcm_not_configured' }, 503)

  let sent = 0
  let failed = 0
  try {
    for (let batch = 0; batch < MAX_BATCHES; batch++) {
      const items = await rpc<Item[]>(env, 'push_claim', { p_limit: BATCH }, fetchImpl)
      if (items.length === 0) break
      const token = await accessToken(account, fetchImpl)
      const dead: string[] = []
      const results = []
      for (const item of items) results.push(await sendItem(account, token, item, dead, fetchImpl))
      await rpc(env, 'push_done', { p_results: results, p_dead_tokens: dead }, fetchImpl)
      sent += results.filter((r) => r.ok).length
      failed += results.filter((r) => !r.ok).length
      if (items.length < BATCH) break
    }
  } catch (error) {
    // Rows taken and not reported are taken again after 2 minutes (push_claim).
    console.error('send-push', error instanceof Error ? error.message : error)
    return json({ error: 'send_failed', sent, failed }, 502)
  }
  return json({ sent, failed })
}

type DenoLike = { serve: (h: (req: Request) => Promise<Response>) => void; env: { get: (name: string) => string | undefined } }
const deno = (globalThis as { Deno?: DenoLike }).Deno
if (deno) {
  const env: Env = {
    supabaseUrl: deno.env.get('SUPABASE_URL'),
    // DAWAI_SECRET_KEY: only if the project turned off its legacy keys (an sb_secret_… key; docs/PUSH.md).
    serviceKey: deno.env.get('DAWAI_SECRET_KEY') || deno.env.get('SUPABASE_SERVICE_ROLE_KEY'),
    serviceAccount: deno.env.get('FCM_SERVICE_ACCOUNT'),
    webhookSecret: deno.env.get('PUSH_WEBHOOK_SECRET'),
  }
  deno.serve((req) => handle(req, env))
}
