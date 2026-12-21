// Local tests of the handler: node --test supabase/functions/resolve-maps-link/index.test.ts
// No network: fetch is faked; JWTs are unsigned (the platform checks signatures before the handler).
import { test } from 'node:test'
import assert from 'node:assert/strict'
import { handle } from './index.ts'

const jwt = (claims: object) => `h.${Buffer.from(JSON.stringify(claims)).toString('base64url')}.s`
const call = (body: unknown, claims: object | null, fetchImpl?: typeof fetch) =>
  handle(new Request('http://local/resolve-maps-link', {
    method: 'POST',
    headers: { 'content-type': 'application/json', ...(claims ? { authorization: `Bearer ${jwt(claims)}` } : {}) },
    body: JSON.stringify(body),
  }), fetchImpl)
const share = (async () => new Response(null, { status: 302, headers: { location: 'https://www.google.com/maps/search/18.053518,+-15.931543/data=!18m1!1e1' } })) as unknown as typeof fetch
const user = (sub: string) => ({ role: 'authenticated', sub, is_anonymous: false })

test('short link of the share button → { lat, lng } only', async () => {
  const res = await call({ url: 'https://maps.app.goo.gl/mJBrC3yskPYcGJY67' }, user('u1'), share)
  assert.equal(res.status, 200)
  assert.deepEqual(await res.json(), { lat: 18.053518, lng: -15.931543 })
})

test('refused: no token, publishable key (anon), anonymous citizen', async () => {
  for (const claims of [null, { role: 'anon' }, { role: 'authenticated', sub: 'c', is_anonymous: true }]) {
    const res = await call({ url: 'https://maps.app.goo.gl/x' }, claims, share)
    assert.equal(res.status, 401)
    assert.deepEqual(await res.json(), { error: 'sign_in_required' })
  }
})

test('refused: any other address (never fetched)', async () => {
  let fetched = 0
  const spy = (async () => { fetched++; return new Response('') }) as unknown as typeof fetch
  for (const url of ['https://evil.example/', 'http://169.254.169.254/latest', 'https://goo.gl/xyz', 'https://www.google.com/search?q=a']) {
    const res = await call({ url }, user('u2'), spy)
    assert.equal(res.status, 400, url)
  }
  assert.equal(fetched, 0)
})

test('no coordinates → 422 no_coordinates; network failure → 502', async () => {
  const noCoords = (async () => new Response(null, { status: 302, headers: { location: 'https://www.google.com/maps/place/Pharmacie' } })) as unknown as typeof fetch
  assert.equal((await call({ url: 'https://maps.app.goo.gl/y' }, user('u3'), noCoords)).status, 422)
  const down = (async () => { throw new Error('offline') }) as unknown as typeof fetch
  assert.equal((await call({ url: 'https://maps.app.goo.gl/y' }, user('u3'), down)).status, 502)
})

test('limit: 20 per account per 10 minutes, others not affected', async () => {
  for (let i = 0; i < 20; i++) assert.equal((await call({ url: 'https://maps.app.goo.gl/z' }, user('busy'), share)).status, 200)
  const res = await call({ url: 'https://maps.app.goo.gl/z' }, user('busy'), share)
  assert.equal(res.status, 429)
  assert.deepEqual(await res.json(), { error: 'too_many_requests' })
  assert.equal((await call({ url: 'https://maps.app.goo.gl/z' }, user('other'), share)).status, 200)
})
