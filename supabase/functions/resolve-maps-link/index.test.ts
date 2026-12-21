// Local tests of the handler: node --test supabase/functions/resolve-maps-link/index.test.ts
// No network: Supabase Auth and Google are faked by one fetch.
import { test } from 'node:test'
import assert from 'node:assert/strict'
import { handle } from './index.ts'

const env = { supabaseUrl: 'https://project.supabase.co', anonKey: 'anon-key' }
// Tokens known to the fake Auth: user id, or anonymous citizen. Anything else: 401 from Auth.
const accounts: Record<string, { id: string; is_anonymous: boolean; role: string }> = {
  'a.pharmacist.1': { id: 'u1', is_anonymous: false, role: 'authenticated' },
  'a.citizen.1': { id: 'c1', is_anonymous: true, role: 'authenticated' },
}
for (let i = 0; i < 3; i++) accounts[`a.user${i}.x`] = { id: `user${i}`, is_anonymous: false, role: 'authenticated' }
let googleCalls = 0
let google: () => Response = () => new Response(null, { status: 302, headers: { location: 'https://www.google.com/maps/search/18.053518,+-15.931543/data=!18m1!1e1' } })
const fakeFetch = (async (input: string | URL, init?: RequestInit) => {
  const url = String(input)
  if (url === `${env.supabaseUrl}/auth/v1/user`) {
    const token = new Headers(init?.headers).get('authorization')?.replace('Bearer ', '') ?? ''
    const account = accounts[token]
    return account ? Response.json(account) : Response.json({ msg: 'invalid JWT' }, { status: 401 })
  }
  googleCalls++
  return google()
}) as unknown as typeof fetch
const call = (body: unknown, token: string | null, headers: Record<string, string> = {}) =>
  handle(new Request('http://local/resolve-maps-link', {
    method: 'POST',
    headers: { 'content-type': 'application/json', ...(token ? { authorization: `Bearer ${token}` } : {}), ...headers },
    body: JSON.stringify(body),
  }), env, fakeFetch)

test('signed-in pharmacist, short link → { lat, lng } only', async () => {
  const res = await call({ url: 'https://maps.app.goo.gl/mJBrC3yskPYcGJY67' }, 'a.pharmacist.1')
  assert.equal(res.status, 200)
  assert.deepEqual(await res.json(), { lat: 18.053518, lng: -15.931543 })
})

test('refused before any Google call: no token, publishable key, anonymous, forged or expired token', async () => {
  googleCalls = 0
  for (const token of [null, 'sb_publishable_abc', 'a.citizen.1', 'forged.token.sig', 'h.' + btoa('{"role":"authenticated","sub":"u1"}') + '.s']) {
    const res = await call({ url: 'https://maps.app.goo.gl/x' }, token)
    assert.equal(res.status, 401, String(token))
    assert.deepEqual(await res.json(), { error: 'sign_in_required' })
  }
  assert.equal(googleCalls, 0)
})

test('Auth unreachable or not configured: refused (never open)', async () => {
  const res = await handle(new Request('http://local', { method: 'POST', headers: { authorization: 'Bearer a.pharmacist.1' }, body: '{"url":"https://maps.app.goo.gl/x"}' }),
    {}, fakeFetch)
  assert.equal(res.status, 401)
  const down = (async () => { throw new Error('offline') }) as unknown as typeof fetch
  const res2 = await handle(new Request('http://local', { method: 'POST', headers: { authorization: 'Bearer a.pharmacist.1' }, body: '{"url":"https://maps.app.goo.gl/x"}' }), env, down)
  assert.equal(res2.status, 401)
})

test('refused: any other address (never fetched)', async () => {
  googleCalls = 0
  for (const url of ['https://evil.example/', 'http://169.254.169.254/latest', 'https://goo.gl/xyz', 'https://www.google.com/search?q=a']) {
    assert.equal((await call({ url }, 'a.pharmacist.1')).status, 400, url)
  }
  assert.equal(googleCalls, 0)
})

test('no coordinates → 422; Google unreachable → 502', async () => {
  google = () => new Response(null, { status: 302, headers: { location: 'https://www.google.com/maps/place/Pharmacie' } })
  assert.equal((await call({ url: 'https://maps.app.goo.gl/y' }, 'a.user0.x')).status, 422)
  google = () => { throw new Error('offline') }
  assert.equal((await call({ url: 'https://maps.app.goo.gl/y' }, 'a.user0.x')).status, 502)
  google = () => new Response(null, { status: 302, headers: { location: 'https://www.google.com/maps/search/18.053518,+-15.931543/' } })
})

test('limit: 20 per account per 10 minutes, others not affected', async () => {
  for (let i = 0; i < 20; i++) assert.equal((await call({ url: 'https://maps.app.goo.gl/z' }, 'a.user1.x')).status, 200)
  const res = await call({ url: 'https://maps.app.goo.gl/z' }, 'a.user1.x')
  assert.equal(res.status, 429)
  assert.deepEqual(await res.json(), { error: 'too_many_requests' })
  assert.equal((await call({ url: 'https://maps.app.goo.gl/z' }, 'a.user2.x')).status, 200)
})
