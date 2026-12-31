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

/** « 5 minutes » in the page's language, rounded up, isolated from the text direction around it. */
function waitText(seconds: number): string {
  const lang = document.documentElement.lang || 'ar'
  const format = new Intl.NumberFormat(lang === 'ar' ? 'ar-u-nu-latn' : lang, { style: 'unit', unit: 'minute', unitDisplay: 'long' })
  return `\u2068${format.format(Math.max(1, Math.ceil(seconds / 60)))}\u2069`
}

/** Supabase Auth error → translated message (never shows raw English server text). */
export function authErrorMessage(raw: unknown, t: Messages): string {
  // The data layer wraps the Supabase AuthError (DataError 'auth'); a network failure is plain.
  if (raw instanceof DataError && raw.code === 'network') return t.auth.errors.network
  const error = raw instanceof DataError && raw.code === 'auth' ? raw.cause : raw
  const e = error as { code?: string; status?: number; name?: string; retry_after?: number } | null
  if (e?.code === 'login_locked') return t.auth.errors.loginLocked.replace('{time}', waitText(e.retry_after ?? 60))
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
