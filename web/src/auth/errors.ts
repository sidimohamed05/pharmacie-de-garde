import { DataError } from '../data'
import type { Messages } from '../i18n/ar'

type ErrorKey = keyof Messages['auth']['errors']

const BY_CODE: Record<string, ErrorKey> = {
  invalid_credentials: 'invalidCredentials',
  email_not_confirmed: 'emailNotConfirmed',
  user_already_exists: 'userExists',
  email_exists: 'userExists',
  weak_password: 'weakPassword',
  same_password: 'samePassword',
  email_address_invalid: 'invalidEmail',
  validation_failed: 'invalidEmail',
  over_request_rate_limit: 'rateLimit',
  over_email_send_rate_limit: 'emailRateLimit',
  signup_disabled: 'signupDisabled',
  email_provider_disabled: 'signupDisabled',
  otp_expired: 'codeInvalid', // Supabase answers this for a wrong code too
  flow_state_expired: 'sessionExpired',
  session_not_found: 'sessionExpired',
  insufficient_aal: 'needsMfa',
}

/** Seconds left if the sign-in was refused because of too many failures (see useLoginLock), else null. */
export function lockSeconds(raw: unknown): number | null {
  const error = raw instanceof DataError && raw.code === 'auth' ? raw.cause : raw
  const e = error as { code?: string; retry_after?: number } | null
  return e?.code === 'login_locked' ? Math.max(1, Math.ceil(e.retry_after ?? 60)) : null
}

/** Supabase Auth error → translated message (never shows raw English server text). */
export function authErrorMessage(raw: unknown, t: Messages): string {
  // The data layer wraps the Supabase AuthError (DataError 'auth'); a network failure is plain.
  if (raw instanceof DataError && raw.code === 'network') return t.auth.errors.network
  const error = raw instanceof DataError && raw.code === 'auth' ? raw.cause : raw
  const e = error as { code?: string; status?: number; name?: string } | null
  if (e?.code && BY_CODE[e.code]) return t.auth.errors[BY_CODE[e.code]]
  if (e?.status === 429) return t.auth.errors.rateLimit
  if (e?.name === 'AuthRetryableFetchError' || e?.status === 0 || error instanceof TypeError) return t.auth.errors.network
  console.error('[auth] unmapped error', error)
  return t.auth.errors.unknown
}

/** The account has a second step (authenticator app): changing the password needs the 6-digit code first. */
export function needsMfa(raw: unknown): boolean {
  const error = raw instanceof DataError && raw.code === 'auth' ? raw.cause : raw
  return (error as { code?: string } | null)?.code === 'insufficient_aal'
}

export const MIN_PASSWORD_LENGTH = 8
