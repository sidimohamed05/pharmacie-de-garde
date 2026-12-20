// Signature of a payment notification: HMAC-SHA256 of "<timestamp>.<raw body>", in hexadecimal.
// Pure functions (Web Crypto only): they run in Deno and in Node.

/** A notification older (or newer) than this is refused: a copied one cannot be sent again later. */
export const MAX_AGE_SECONDS = 300

export type SignatureCheck = 'ok' | 'missing_signature' | 'bad_timestamp' | 'bad_signature'

function fromHex(hex: string): Uint8Array<ArrayBuffer> | null {
  if (!/^[0-9a-f]{64}$/i.test(hex)) return null
  return Uint8Array.from(hex.match(/../g)!, (pair) => parseInt(pair, 16))
}

/** `rawBody` must be the text exactly as received, before any JSON.parse. `now` in seconds. */
export async function checkSignature(
  secret: string,
  rawBody: string,
  timestamp: string | null,
  signature: string | null,
  now: number = Date.now() / 1000,
): Promise<SignatureCheck> {
  if (!timestamp || !signature) return 'missing_signature'
  if (!/^\d{1,12}$/.test(timestamp) || Math.abs(now - Number(timestamp)) > MAX_AGE_SECONDS) return 'bad_timestamp'
  const bytes = fromHex(signature.replace(/^sha256=/i, ''))
  if (!bytes || !secret) return 'bad_signature'
  const encoder = new TextEncoder()
  const key = await crypto.subtle.importKey('raw', encoder.encode(secret), { name: 'HMAC', hash: 'SHA-256' }, false, ['verify'])
  // verify() compares in constant time.
  return (await crypto.subtle.verify('HMAC', key, bytes, encoder.encode(`${timestamp}.${rawBody}`))) ? 'ok' : 'bad_signature'
}
