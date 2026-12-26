// node --test supabase/functions/lookup-product/index.test.ts (no network: everything is faked)
import assert from 'node:assert/strict'
import { test } from 'node:test'
import { askSource, handle, isPublicCode } from './index.ts'

const env = { supabaseUrl: 'https://project.test', anonKey: 'anon', serviceKey: 'sb_secret_test' }
const token = 'a.b.c'

function fake(source: () => Response | Promise<Response>, user: object = { id: 'u1', role: 'authenticated' }) {
  const calls: { url: string; init?: RequestInit }[] = []
  const impl = (async (url: string | URL | Request, init?: RequestInit) => {
    calls.push({ url: String(url), init })
    if (String(url).endsWith('/auth/v1/user')) return Response.json(user)
    if (String(url).includes('openbeautyfacts')) return source()
    return new Response(null, { status: 204 })
  }) as typeof fetch
  return { calls, impl }
}

const request = (code: unknown, auth = true) =>
  new Request('https://fn.test', {
    method: 'POST',
    headers: auth ? { authorization: `Bearer ${token}` } : {},
    body: JSON.stringify({ code }),
  })

test('only real article numbers', () => {
  for (const ok of ['12345678', '360052335143', '3600523351435', '36005233514350']) assert.ok(isPublicCode(ok), ok)
  for (const no of ['2990000000015', '123', 'ABC12345', '3600523351435/../x']) assert.ok(!isPublicCode(no), no)
})

test('found: name and brand stored with the server key, only the code sent outside', async () => {
  const f = fake(() => Response.json({ status: 1, product: { product_name: ' Crème  mains ', brands: 'Marque, Autre' } }))
  const res = await handle(request('3600523351435'), env, f.impl)
  assert.deepEqual(await res.json(), { found: true })
  const outside = f.calls.find((c) => c.url.includes('openbeautyfacts'))!
  assert.ok(outside.url.includes('/product/3600523351435.json'))
  assert.deepEqual(outside.init?.headers, { 'User-Agent': 'Dawai/1.0' })
  const stored = f.calls.find((c) => c.url.includes('store_external_product'))!
  assert.deepEqual(JSON.parse(String(stored.init?.body)), { p_code: '3600523351435', p_found: true, p_name: 'Crème mains', p_brand: 'Marque' })
  assert.equal((stored.init?.headers as Record<string, string>).apikey, 'sb_secret_test')
})

test('not found (404, status 0) is remembered', async () => {
  const f = fake(() => Response.json({ status: 0 }, { status: 404 }))
  const res = await handle(request('9990000000017'), env, f.impl)
  assert.deepEqual(await res.json(), { found: false })
  assert.ok(f.calls.some((c) => c.url.includes('store_external_product')))
})

test('source down or too slow: skipped, nothing remembered', async () => {
  for (const source of [() => new Response('x', { status: 500 }), () => Promise.reject(new Error('timeout'))]) {
    const f = fake(source)
    const res = await handle(request('9990000000017'), env, f.impl)
    assert.deepEqual(await res.json(), { found: false, unavailable: true })
    assert.ok(!f.calls.some((c) => c.url.includes('store_external_product')))
  }
})

test('refused without a signed-in pharmacist, or with a bad code', async () => {
  const f = fake(() => Response.json({ status: 0 }))
  assert.equal((await handle(request('9990000000017', false), env, f.impl)).status, 401)
  const anon = fake(() => Response.json({ status: 0 }), { id: 'u2', is_anonymous: true })
  assert.equal((await handle(request('9990000000017'), env, anon.impl)).status, 401)
  assert.equal((await handle(request('2990000000015'), env, f.impl)).status, 400)
  assert.equal((await handle(request(42), env, f.impl)).status, 400)
})

test('a source that never answers is cut after the delay', async () => {
  const slow = ((_url: string, init?: RequestInit) =>
    new Promise<Response>((_resolve, reject) => init?.signal?.addEventListener('abort', () => reject(new Error('aborted'))))) as unknown as typeof fetch
  const started = Date.now()
  const keep = setTimeout(() => undefined, 6000) // AbortSignal.timeout alone does not keep Node alive
  assert.equal(await askSource('9990000000017', slow), null)
  clearTimeout(keep)
  assert.ok(Date.now() - started >= 3900)
})
