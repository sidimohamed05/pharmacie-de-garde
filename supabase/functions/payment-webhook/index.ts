// payment-webhook: notification of a payment provider -> subscription extended. STRUCTURE ONLY, not connected.
//   POST /functions/v1/payment-webhook/bankily
//   POST /functions/v1/payment-webhook/masrvi
// Deploy with verify_jwt = false: the provider has no Supabase session, the signature is the only proof.
// Until a provider is connected, a valid notification gets 501 (never 200): the provider keeps it as
// not delivered and nothing is lost in silence.
//
// To connect one: 1. its parse() and headers in providers.ts; 2. its secret; 3. a migration with a table of
// payments (unique provider + transaction id) and a function for service_role only, which checks the amount
// against private.subscription_settings and calls private.extend_subscription (023); 4. call it below.
import { PROVIDERS } from './providers.ts'
import { checkSignature } from './signature.ts'

const MAX_BODY = 100_000

function json(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), { status, headers: { 'Content-Type': 'application/json' } })
}

// No CORS headers: servers call this, never a browser.
Deno.serve(async (req: Request) => {
  if (req.method !== 'POST') return json({ error: 'method_not_allowed' }, 405)

  const name = new URL(req.url).pathname.split('/').filter(Boolean).pop() ?? ''
  const provider = Object.hasOwn(PROVIDERS, name) ? PROVIDERS[name] : null
  if (!provider) return json({ error: 'unknown_provider' }, 404)

  const secret = Deno.env.get(provider.secretName)
  if (!secret) return json({ error: 'provider_not_configured' }, 503)

  const rawBody = await req.text()
  if (rawBody.length > MAX_BODY) return json({ error: 'body_too_large' }, 413)

  const check = await checkSignature(secret, rawBody, req.headers.get(provider.timestampHeader), req.headers.get(provider.signatureHeader))
  if (check !== 'ok') {
    console.warn('payment-webhook refused', name, check) // never the body, the signature or the key
    return json({ error: check }, 401)
  }

  let body: unknown
  try {
    body = JSON.parse(rawBody)
  } catch {
    return json({ error: 'invalid_body' }, 400)
  }

  const payment = provider.parse(body)
  if (!payment) return json({ error: 'not_implemented' }, 501)

  // TODO (see the top of the file): record the payment once, check the amount, extend the subscription.
  return json({ error: 'not_implemented' }, 501)
})
