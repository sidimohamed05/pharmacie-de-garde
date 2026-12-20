// One entry per payment provider. Nothing here is connected yet.
// Keys are Edge Function secrets (Supabase → Edge Functions → Secrets), never in the code.

export type Payment = {
  /** The provider's own id of the payment: the same one sent twice must count once. */
  transactionId: string
  pharmacyId: string
  amountMru: number
}

export type Provider = {
  /** Name of the secret that holds the signing key. */
  secretName: string
  // TO CONFIRM with each provider's documentation: header names, what is signed, and how.
  signatureHeader: string
  timestampHeader: string
  /** Reads the notification; null = not a completed payment. */
  parse: (body: unknown) => Payment | null
}

const notConnected = (): null => null

export const PROVIDERS: Record<string, Provider> = {
  // Bankily (BPM). TODO: parse() from the real notification.
  bankily: { secretName: 'BANKILY_WEBHOOK_SECRET', signatureHeader: 'x-signature', timestampHeader: 'x-timestamp', parse: notConnected },
  // Masrvi (BMCI). TODO: parse() from the real notification.
  masrvi: { secretName: 'MASRVI_WEBHOOK_SECRET', signatureHeader: 'x-signature', timestampHeader: 'x-timestamp', parse: notConnected },
}
