// node --test supabase/functions/password-login/
import assert from 'node:assert/strict'
import { test } from 'node:test'
import { handle, type Env } from './index.ts'

const env: Env = { supabaseUrl: 'http://x', anonKey: 'anon', serviceKey: 'service' }

/** Fake backend: `wait` answers « begin » and « failed »; `auth` is Supabase Auth's answer. */
function backend(o: { wait?: { begin?: number; failed?: number }; auth?: [number, object]; guardDown?: boolean }) {
  const calls: string[] = []
  const impl = (async (url: string) => {
    const name = String(url).split('/').pop()!.split('?')[0]
    calls.push(name)
    if (name === 'token') {
      const [status, body] = o.auth ?? [200, { access_token: 'a', refresh_token: 'r' }]
      return new Response(JSON.stringify(body), { status })
    }
    if (o.guardDown) return new Response('{}', { status: 404 })
    if (name === 'login_attempt_begin') return new Response(String(o.wait?.begin ?? 0))
    if (name === 'login_attempt_failed') return new Response(String(o.wait?.failed ?? 0))
    return new Response(null, { status: 204 })
  }) as typeof fetch
  return { impl, calls }
}

const post = (body: unknown = { email: 'a@b.c', password: 'secret' }) =>
  new Request('http://x/f', { method: 'POST', body: JSON.stringify(body), headers: { 'cf-connecting-ip': '192.0.2.1' } })

async function run(o: Parameters<typeof backend>[0], req = post()) {
  const b = backend(o)
  const res = await handle(req, env, b.impl)
  return { status: res.status, body: await res.json(), calls: b.calls }
}

test('right password: the session, and the count is cleared', async () => {
  const r = await run({})
  assert.deepEqual(r.body, { access_token: 'a', refresh_token: 'r' })
  assert.deepEqual(r.calls, ['login_attempt_begin', 'token', 'login_attempt_succeeded'])
})

test('wrong password', async () => {
  const r = await run({ auth: [400, { error_code: 'invalid_credentials' }] })
  assert.equal(r.status, 400)
  assert.equal(r.body.login_error, 'invalid_credentials')
  assert.equal(r.calls.at(-1), 'login_attempt_failed')
})

test('the failure that locks says how long', async () => {
  const r = await run({ auth: [400, { error_code: 'invalid_credentials' }], wait: { failed: 60 } })
  assert.equal(r.status, 429)
  assert.deepEqual(r.body, { login_error: 'login_locked', retry_after: 60 })
})

test('locked: the password is not even tried', async () => {
  const r = await run({ wait: { begin: 240 } })
  assert.deepEqual(r.body, { login_error: 'login_locked', retry_after: 240 })
  assert.deepEqual(r.calls, ['login_attempt_begin'])
})

test('unconfirmed e-mail or a busy Auth does not count', async () => {
  for (const [status, code] of [[400, 'email_not_confirmed'], [429, 'over_request_rate_limit']] as const) {
    const r = await run({ auth: [status, { error_code: code }] })
    assert.equal(r.status, status)
    assert.equal(r.body.login_error, code)
    assert.equal(r.calls.at(-1), 'login_attempt_cancelled')
  }
})

test('guard missing (migration not pasted): says so, without checking', async () => {
  const r = await run({ guardDown: true })
  assert.equal(r.status, 503)
  assert.equal(r.body.login_error, 'guard_unavailable')
  assert.ok(!r.calls.includes('token'))
})

test('bad body', async () => {
  const r = await run({}, post({ email: 'a@b.c' }))
  assert.equal(r.status, 400)
  assert.deepEqual(r.calls, [])
})
