// Local tests: node --test supabase/functions/send-push/index.test.ts
// No network: Supabase (push_claim / push_done), Google (access token) and FCM are faked by one fetch.
import { test } from 'node:test'
import assert from 'node:assert/strict'
import { handle } from './index.ts'
import { resetTokenCache } from './fcm.ts'
import { buildMessage } from './messages.ts'

const keys = (await crypto.subtle.generateKey(
  { name: 'RSASSA-PKCS1-v1_5', modulusLength: 2048, publicExponent: new Uint8Array([1, 0, 1]), hash: 'SHA-256' },
  true,
  ['sign', 'verify'],
)) as CryptoKeyPair
const pkcs8 = Buffer.from(await crypto.subtle.exportKey('pkcs8', keys.privateKey)).toString('base64')
const serviceAccount = JSON.stringify({
  project_id: 'dawai-test',
  client_email: 'push@dawai-test.iam.gserviceaccount.com',
  private_key: `-----BEGIN PRIVATE KEY-----\n${pkcs8.match(/.{1,64}/g)!.join('\n')}\n-----END PRIVATE KEY-----\n`,
})
const env = { supabaseUrl: 'https://project.supabase.co', serviceKey: 'sb_secret_test', serviceAccount, webhookSecret: 'a-long-random-secret' }

type Call = { url: string; headers: Headers; body: string }
function fakeBackend(items: unknown[], fcm: (device: string) => Response) {
  const calls: Call[] = []
  let claimed = false
  const fetchImpl = (async (input: string | URL, init?: RequestInit) => {
    const call = { url: String(input), headers: new Headers(init?.headers), body: String(init?.body ?? '') }
    calls.push(call)
    if (call.url.endsWith('/rest/v1/rpc/push_claim')) {
      const batch = claimed ? [] : items
      claimed = true
      return Response.json(batch)
    }
    if (call.url.endsWith('/rest/v1/rpc/push_done')) return new Response(null, { status: 204 })
    if (call.url === 'https://oauth2.googleapis.com/token') return Response.json({ access_token: 'google-access', expires_in: 3600 })
    if (call.url.startsWith('https://fcm.googleapis.com/')) return fcm(JSON.parse(call.body).message.token)
    return new Response('unexpected', { status: 500 })
  }) as unknown as typeof fetch
  return { calls, fetchImpl }
}
const post = (headers: Record<string, string> = { 'x-dawai-push-secret': env.webhookSecret }) =>
  new Request('http://local/send-push', { method: 'POST', headers, body: JSON.stringify({ record: { id: 999 } }) })

test('refuses other methods, a wrong secret, and a missing configuration', async () => {
  const { fetchImpl, calls } = fakeBackend([], () => new Response())
  assert.equal((await handle(new Request('http://local/send-push'), env, fetchImpl)).status, 405)
  assert.equal((await handle(post({}), env, fetchImpl)).status, 403)
  assert.equal((await handle(post({ 'x-dawai-push-secret': 'a-long-random-secreT' }), env, fetchImpl)).status, 403)
  assert.equal((await handle(post(), { ...env, webhookSecret: undefined }, fetchImpl)).status, 503)
  assert.equal((await handle(post(), { ...env, serviceAccount: '{"nope":1}' }, fetchImpl)).status, 503)
  assert.equal(calls.length, 0)
})

test('sends each queued row to every device, in its language, and reports sent rows and dead devices', async () => {
  resetTokenCache()
  const items = [
    { id: 1, kind: 'reservation_new', args: { code: 'DW-AB12', medicine: 'Doliprane 1000', quantity: 2, reservation_id: '11111111-1111-4111-8111-111111111111' },
      devices: [{ token: 'dev-owner', lang: 'ar' }, { token: 'dev-removed', lang: 'ar' }] },
    { id: 2, kind: 'reservation_accepted', args: { code: 'DW-CD34', medicine: 'Amoxil', pharmacy: 'Pharmacie Ksar', expires_at: '2026-12-21T14:05:00Z', reservation_id: '22222222-2222-4222-8222-222222222222' },
      devices: [{ token: 'dev-citizen', lang: 'fr' }] },
    { id: 3, kind: 'subscription_ending', args: { pharmacy: 'Test' }, devices: [] },
  ]
  const { fetchImpl, calls } = fakeBackend(items, (device) =>
    device === 'dev-removed' ? Response.json({ error: { status: 'NOT_FOUND', details: [{ errorCode: 'UNREGISTERED' }] } }, { status: 404 }) : Response.json({ name: 'x' }))
  const res = await handle(post(), env, fetchImpl)
  assert.equal(res.status, 200)
  assert.deepEqual(await res.json(), { sent: 3, failed: 0 })

  const claim = calls.find((c) => c.url.endsWith('push_claim'))!
  assert.equal(claim.headers.get('apikey'), 'sb_secret_test')
  assert.equal(claim.headers.get('authorization'), null) // a new secret key is not a JWT

  // Google: a signed assertion for the FCM scope, checked with the public key.
  const google = calls.find((c) => c.url === 'https://oauth2.googleapis.com/token')!
  const assertion = new URLSearchParams(google.body).get('assertion')!
  const [h, p, s] = assertion.split('.')
  const claims = JSON.parse(Buffer.from(p, 'base64url').toString())
  assert.equal(claims.scope, 'https://www.googleapis.com/auth/firebase.messaging')
  assert.equal(claims.iss, 'push@dawai-test.iam.gserviceaccount.com')
  assert.ok(await crypto.subtle.verify('RSASSA-PKCS1-v1_5', keys.publicKey, Buffer.from(s, 'base64url'), new TextEncoder().encode(`${h}.${p}`)))

  const sends = calls.filter((c) => c.url.startsWith('https://fcm.googleapis.com/v1/projects/dawai-test/messages:send'))
  assert.equal(sends.length, 3)
  assert.equal(sends[0].headers.get('authorization'), 'Bearer google-access')
  const toOwner = JSON.parse(sends[0].body).message
  assert.equal(toOwner.notification.title, 'حجز جديد')
  assert.match(toOwner.notification.body, /Doliprane 1000/)
  assert.deepEqual(toOwner.data, { kind: 'reservation_new', url: '/pro/requests' })
  assert.equal(toOwner.android.notification.channel_id, 'dawai_bookings')
  const toCitizen = JSON.parse(sends[2].body).message
  assert.equal(toCitizen.notification.title, 'Réservation acceptée')
  assert.match(toCitizen.notification.body, /14:05/)
  assert.equal(toCitizen.data.url, '/r/22222222-2222-4222-8222-222222222222')

  const done = JSON.parse(calls.find((c) => c.url.endsWith('push_done'))!.body)
  assert.deepEqual(done.p_results, [{ id: 1, ok: true }, { id: 2, ok: true }, { id: 3, ok: true }])
  assert.deepEqual(done.p_dead_tokens, ['dev-removed'])
})

test('a passing FCM error leaves the row to be tried again; a legacy service key is also sent as bearer', async () => {
  resetTokenCache()
  const items = [{ id: 7, kind: 'reservation_rejected', args: { pharmacy: 'P', reason: 'Rupture' }, devices: [{ token: 'dev', lang: 'en' }] }]
  const { fetchImpl, calls } = fakeBackend(items, () => Response.json({ error: { status: 'UNAVAILABLE' } }, { status: 503 }))
  const res = await handle(post(), { ...env, serviceKey: 'eyJ.legacy.jwt' }, fetchImpl)
  assert.deepEqual(await res.json(), { sent: 0, failed: 1 })
  assert.equal(calls[0].headers.get('authorization'), 'Bearer eyJ.legacy.jwt')
  const done = JSON.parse(calls.find((c) => c.url.endsWith('push_done'))!.body)
  assert.deepEqual(done.p_results, [{ id: 7, ok: false, error: 'fcm_503_UNAVAILABLE' }])
})

test('texts: values isolated for bidi, unknown language falls back to Arabic, links only to app pages', () => {
  const m = buildMessage('reservation_rejected', 'xx', { pharmacy: 'Pharmacie', reason: 'Rupture de stock', reservation_id: '../../evil' })
  assert.equal(m.title, 'تعذّر حجزك')
  assert.equal(m.body, '\u2068Pharmacie\u2069: \u2068Rupture de stock\u2069')
  assert.equal(m.url, '/r')
  assert.equal(buildMessage('subscription_ending', 'en', { pharmacy: 'X' }).url, '/pro/subscription')
})

test('expiry_soon: grammar of the count, only-expired variant, link to the expiry page', () => {
  const ar = (count: number, expired = 0) => buildMessage('expiry_soon', 'ar', { pharmacy: 'P', count, expired })
  assert.equal(ar(5).title, '\u20685\u2069 أدوية تنتهي صلاحيتها خلال 3 أشهر')
  assert.equal(ar(1).title, 'دواء واحد تنتهي صلاحيته خلال 3 أشهر')
  assert.equal(ar(2).title, 'دواءان تنتهي صلاحيتهما خلال 3 أشهر')
  assert.equal(ar(12).title, '\u206812\u2069 دواءً تنتهي صلاحيتها خلال 3 أشهر')
  assert.equal(ar(0, 3).title, '\u20683\u2069 من الأدوية منتهية الصلاحية في مخزونك')
  assert.equal(buildMessage('expiry_soon', 'en', { pharmacy: 'P', count: 4, expired: 0 }).title, '\u20684\u2069 medicines expire within 3 months')
  assert.equal(buildMessage('expiry_soon', 'fr', { pharmacy: 'P', count: 1, expired: 0 }).title, '1 médicament expire dans 3 mois')
  assert.equal(ar(5).url, '/pro/expiry')
  assert.equal(ar(5).channel, 'dawai_general')
})

test('viewer kinds: texts in each language and the page each one opens', () => {
  assert.equal(buildMessage('viewer_request', 'ar', { pharmacy: 'P', name: 'N' }).url, '/pro/team')
  assert.equal(buildMessage('viewer_invite', 'fr', { pharmacy: 'P' }).url, '/pro/links')
  assert.equal(buildMessage('pharmacy_suspended', 'en', { pharmacy: 'P' }).url, '/pro')
  const daily = buildMessage('viewer_daily', 'en', { pharmacies: 2, sales: 7, revenue: 1500 })
  assert.equal(daily.url, '/pro')
  assert.equal(daily.channel, 'dawai_general')
  assert.match(daily.body, /7/)
})
