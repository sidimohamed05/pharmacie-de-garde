// Firebase Cloud Messaging, HTTP v1 API. The service account comes from a Supabase secret
// (FCM_SERVICE_ACCOUNT, the whole JSON file), never from the code. Only WebCrypto: no library.
import type { Message } from './messages.ts'

export type ServiceAccount = { project_id: string; client_email: string; private_key: string; token_uri?: string }

const SCOPE = 'https://www.googleapis.com/auth/firebase.messaging'
const GOOGLE_TOKEN_URI = 'https://oauth2.googleapis.com/token'

export function parseServiceAccount(raw: string | undefined): ServiceAccount | null {
  if (!raw) return null
  try {
    const account = JSON.parse(raw) as Partial<ServiceAccount>
    if (!account.project_id || !account.client_email || !account.private_key?.includes('PRIVATE KEY')) return null
    return account as ServiceAccount
  } catch {
    return null
  }
}

const base64url = (bytes: Uint8Array) => btoa(String.fromCharCode(...bytes)).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '')
const encode = (value: unknown) => base64url(new TextEncoder().encode(JSON.stringify(value)))

async function signedAssertion(account: ServiceAccount, now: number): Promise<string> {
  const pem = account.private_key.replace(/-----[^-]+-----/g, '').replace(/\s/g, '')
  const der = Uint8Array.from(atob(pem), (c) => c.charCodeAt(0))
  const key = await crypto.subtle.importKey('pkcs8', der, { name: 'RSASSA-PKCS1-v1_5', hash: 'SHA-256' }, false, ['sign'])
  const unsigned = `${encode({ alg: 'RS256', typ: 'JWT' })}.${encode({
    iss: account.client_email,
    scope: SCOPE,
    aud: account.token_uri ?? GOOGLE_TOKEN_URI,
    iat: now,
    exp: now + 3600,
  })}`
  const signature = new Uint8Array(await crypto.subtle.sign('RSASSA-PKCS1-v1_5', key, new TextEncoder().encode(unsigned)))
  return `${unsigned}.${base64url(signature)}`
}

// One access token per instance, renewed 5 minutes before it ends.
let cached: { email: string; token: string; until: number } | null = null

export async function accessToken(account: ServiceAccount, fetchImpl: typeof fetch): Promise<string> {
  const now = Math.floor(Date.now() / 1000)
  if (cached && cached.email === account.client_email && cached.until > now + 300) return cached.token
  const res = await fetchImpl(account.token_uri ?? GOOGLE_TOKEN_URI, {
    method: 'POST',
    headers: { 'content-type': 'application/x-www-form-urlencoded' },
    body: new URLSearchParams({ grant_type: 'urn:ietf:params:oauth:grant-type:jwt-bearer', assertion: await signedAssertion(account, now) }),
  })
  const body = (await res.json().catch(() => ({}))) as { access_token?: string; expires_in?: number; error?: string }
  if (!res.ok || !body.access_token) throw new Error(`google_token_${res.status}_${body.error ?? ''}`)
  cached = { email: account.client_email, token: body.access_token, until: now + (body.expires_in ?? 3600) }
  return body.access_token
}

export function resetTokenCache(): void {
  cached = null
}

export type SendResult = 'sent' | 'dead' | { error: string }

/** One device. 'dead': Firebase no longer knows it (app removed): the database forgets it. */
export async function sendToDevice(
  account: ServiceAccount,
  token: string,
  device: string,
  message: Message,
  data: Record<string, string>,
  fetchImpl: typeof fetch,
): Promise<SendResult> {
  const res = await fetchImpl(`https://fcm.googleapis.com/v1/projects/${encodeURIComponent(account.project_id)}/messages:send`, {
    method: 'POST',
    headers: { authorization: `Bearer ${token}`, 'content-type': 'application/json' },
    body: JSON.stringify({
      message: {
        token: device,
        notification: { title: message.title, body: message.body },
        data: { ...data, url: message.url },
        android: {
          priority: 'HIGH',
          notification: {
            channel_id: message.channel,
            sound: 'default',
            notification_priority: 'PRIORITY_HIGH', // Android 7 and older (no channels): pop-up
            visibility: 'PUBLIC',
            default_vibrate_timings: true,
          },
        },
      },
    }),
  })
  if (res.ok) {
    await res.body?.cancel()
    return 'sent'
  }
  const text = await res.text().catch(() => '')
  if (res.status === 401) resetTokenCache() // next batch asks Google for a new access token
  if (res.status === 404 || /UNREGISTERED/.test(text) || (res.status === 400 && /registration token/i.test(text))) return 'dead'
  const status = /"status":\s*"(\w+)"/.exec(text)?.[1]
  return { error: `fcm_${res.status}${status ? `_${status}` : ''}` }
}
