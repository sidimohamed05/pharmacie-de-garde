import { client, fail, failServer } from './client'
import { DataError } from './types'

/*
 * Supervisor account (035): a separate account without a pharmacy, protected by two-step
 * verification (TOTP, Supabase MFA). The server refuses every supervisor function to a session
 * that is not aal2 once the supervisor has linked an authenticator app.
 */

export type AdminStatus = {
  /** The account is in the supervisor list (whatever the assurance level). */
  is_admin: boolean
  /** An authenticator app is linked (verified TOTP factor). */
  mfa_enrolled: boolean
  /** The current session was opened with the second step. */
  aal2: boolean
  /** The server accepts supervisor calls from this session. */
  allowed: boolean
  /** The account belongs to a pharmacy (active member). */
  has_pharmacy: boolean
}

export async function getAdminStatus(): Promise<AdminStatus> {
  const { data, error } = await client().rpc('admin_status')
  if (error) failServer('getAdminStatus', error)
  return data as AdminStatus
}

function mfaFail(scope: string, error: unknown): never {
  console.error(`[data:${scope}]`, error)
  throw new DataError('auth', error)
}

/** Id of the linked authenticator app, or null. */
export async function getTotpFactorId(): Promise<string | null> {
  const { data, error } = await client().auth.mfa.listFactors()
  if (error) fail('getTotpFactorId', error)
  return data.totp[0]?.id ?? null
}

/** Second step at sign-in: the 6-digit code of the app. A wrong or expired code is a DataError('auth'). */
export async function verifyTotpCode(code: string): Promise<void> {
  const factorId = await getTotpFactorId()
  if (!factorId) throw new DataError('unknown')
  const { error } = await client().auth.mfa.challengeAndVerify({ factorId, code: code.replace(/\s/g, '') })
  if (error) mfaFail('verifyTotpCode', error)
  await client().auth.refreshSession()
}

export type TotpEnrollment = {
  factorId: string
  /** Image (data: URI, SVG) of the QR code. */
  qrCode: string
  /** The same key, to type by hand. */
  secret: string
}

/** Starts linking an authenticator app (an unfinished earlier attempt is removed first). */
export async function startTotpEnrollment(): Promise<TotpEnrollment> {
  const { data: factors, error: listError } = await client().auth.mfa.listFactors()
  if (listError) fail('startTotpEnrollment', listError)
  for (const f of factors.all) {
    if (f.factor_type === 'totp' && f.status === 'unverified') await client().auth.mfa.unenroll({ factorId: f.id })
  }
  const { data, error } = await client().auth.mfa.enroll({ factorType: 'totp', friendlyName: 'Dawaï' })
  if (error) mfaFail('startTotpEnrollment', error)
  return { factorId: data.id, qrCode: data.totp.qr_code, secret: data.totp.secret }
}

/** Finishes linking: the code shown by the app proves the phone has the key. */
export async function finishTotpEnrollment(factorId: string, code: string): Promise<void> {
  const { error } = await client().auth.mfa.challengeAndVerify({ factorId, code: code.replace(/\s/g, '') })
  if (error) mfaFail('finishTotpEnrollment', error)
  await client().auth.refreshSession()
}
