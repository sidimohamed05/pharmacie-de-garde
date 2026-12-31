import { forgetSellData } from './offline/sales'
import { forgetMemberships } from './pharmacy'
import { forgetStockCache } from './stock'
import type { Session } from '@supabase/supabase-js'
import { client, failServer } from './client'
import { writeLocal } from './offline/db'
import { DataError, type Unsubscribe } from './types'
import { forgetPushToken } from './push'
import type { AccountKind } from './viewer'

/*
 * Pharmacist accounts (Supabase Auth: email + password; confirmation and reset by an emailed code).
 * Every failure is a DataError('auth') with the Supabase AuthError in `cause`
 * (auth/errors.ts turns it into a sentence).
 */

export type AuthSession = Session

function authFail(error: unknown): never {
  throw new DataError('auth', error)
}

/** Current session (also reads the tokens of an email link in the URL). */
export async function getAuthSession(): Promise<AuthSession | null> {
  const { data } = await client().auth.getSession()
  return data.session
}

/** Calls `onChange` on every sign-in / sign-out / refresh. Keep the callback synchronous. */
export function onAuthChange(onChange: (session: AuthSession | null) => void): Unsubscribe {
  const { data } = client().auth.onAuthStateChange((_event, session) => onChange(session))
  return () => data.subscription.unsubscribe()
}

/**
 * Password sign-in through the Edge Function password-login, which counts the failures and locks for a
 * while (DataError 'auth', cause { code: 'login_locked', retry_after: seconds }).
 * If the function gives no verdict (not deployed, 090 not run, unreachable) the sign-in goes straight
 * to Supabase Auth, so that a missing piece never shuts everybody out.
 */
export async function signIn(email: string, password: string): Promise<void> {
  const { data, error } = await client().functions.invoke('password-login', { body: { email, password } })
  if (data?.access_token && data.refresh_token) {
    const set = await client().auth.setSession({ access_token: data.access_token, refresh_token: data.refresh_token })
    if (set.error) authFail(set.error)
    return
  }
  const refusal = await loginRefusal(error)
  if (refusal) authFail(refusal)
  const direct = await client().auth.signInWithPassword({ email, password })
  if (direct.error) authFail(direct.error)
}

/** The function's verdict ({ login_error }), or null when it did not give one. */
async function loginRefusal(error: unknown): Promise<{ code: string; status: number; retry_after?: number } | null> {
  const response = (error as { context?: unknown } | null)?.context
  if (!(response instanceof Response)) return null
  const body = (await response.json().catch(() => null)) as { login_error?: string; retry_after?: number } | null
  if (!body?.login_error || body.login_error === 'guard_unavailable') return null
  return { code: body.login_error, status: response.status, retry_after: body.retry_after }
}

/** What the person said at sign-up: they own a pharmacy, or they work in one (join code). */
export type SignupRole = 'owner' | 'worker'

/**
 * The pharmacy being created, as typed so far (sign-up, then the creation page). Kept in the
 * account's user metadata until the pharmacy exists, so nothing is ever typed twice, on any device.
 * Phones are the 8 local digits. Only a draft: create_pharmacy checks everything again.
 */
export type PharmacyDraft = {
  name?: string
  quartier?: string
  phone?: string
  /** Null: same as the phone. */
  whatsapp?: string | null
  address?: string
  lat?: number
  lng?: number
  maps_url?: string
}

/** Role and pharmacy draft saved with the account (null for accounts made before them). */
export function signupInfo(session: AuthSession | null): { role: SignupRole | null; pharmacy: PharmacyDraft | null; joinCode: string | null } {
  const meta = (session?.user.user_metadata ?? {}) as { signup_role?: unknown; pharmacy?: unknown; join_code?: unknown }
  const role = meta.signup_role === 'owner' || meta.signup_role === 'worker' ? meta.signup_role : null
  const pharmacy = meta.pharmacy && typeof meta.pharmacy === 'object' ? (meta.pharmacy as PharmacyDraft) : null
  const joinCode = typeof meta.join_code === 'string' && meta.join_code ? meta.join_code : null
  return { role, pharmacy, joinCode }
}

/** Saves the draft (null: removes it, once the pharmacy exists). Fails quietly: it is only a convenience. */
export async function savePharmacyDraft(draft: PharmacyDraft | null): Promise<void> {
  const { error } = await client().auth.updateUser({ data: { pharmacy: draft } })
  if (error) console.error('[data:savePharmacyDraft]', error)
}

/**
 * signedIn = true when email confirmation is off (the account is usable at once).
 * alreadyRegistered = this email already has a confirmed account: Supabase then answers with a user
 * whose `identities` is empty (and sends no email), or with user_already_exists when confirmation is off.
 */
export async function signUp(input: {
  fullName: string
  email: string
  password: string
  redirectTo: string
  /**
   * The kind of account, chosen on the first screen and never changed by the person (044):
   * 'pharmacist' (owner or worker) or 'viewer' (group manager, no pharmacy of his own).
   */
  accountKind: AccountKind
  /** Pharmacist only. */
  role?: SignupRole
  pharmacy?: PharmacyDraft
  /** Code of the invitation link the person came from (worker). */
  joinCode?: string | null
  /** The person's own number (+222XXXXXXXX), copied to profiles.phone by the server (030). */
  phone?: string | null
}): Promise<{ signedIn: boolean; alreadyRegistered: boolean }> {
  const { data, error } = await client().auth.signUp({
    email: input.email,
    password: input.password,
    options: {
      data: {
        full_name: input.fullName,
        account_kind: input.accountKind,
        ...(input.accountKind === 'pharmacist' && input.role ? { signup_role: input.role } : {}),
        ...(input.phone ? { phone: input.phone } : {}),
        ...(input.accountKind === 'pharmacist' && input.role === 'owner' && input.pharmacy ? { pharmacy: input.pharmacy } : {}),
        ...(input.accountKind === 'pharmacist' && input.role === 'worker' && input.joinCode ? { join_code: input.joinCode } : {}),
      },
      emailRedirectTo: input.redirectTo,
    },
  })
  if (error && (error.code === 'user_already_exists' || error.code === 'email_exists')) return { signedIn: false, alreadyRegistered: true }
  if (error) authFail(error)
  const identities = data.user?.identities
  return { signedIn: Boolean(data.session), alreadyRegistered: Array.isArray(identities) && identities.length === 0 }
}

export async function resendConfirmation(email: string, redirectTo: string): Promise<void> {
  const { error } = await client().auth.resend({ type: 'signup', email, options: { emailRedirectTo: redirectTo } })
  if (error) authFail(error)
}

/** Digits of the emailed code: « Email OTP Length » in the Supabase dashboard must be the same. */
export const EMAIL_CODE_LENGTH = 6

/** Code of the confirmation email: confirms the account and signs in. */
export async function verifySignupCode(email: string, code: string): Promise<void> {
  const { error } = await client().auth.verifyOtp({ email, token: code, type: 'signup' })
  if (error) authFail(error)
}

/** Code of the reset email: opens the recovery session, then updatePassword() sets the new one. */
export async function verifyRecoveryCode(email: string, code: string): Promise<void> {
  const { error } = await client().auth.verifyOtp({ email, token: code, type: 'recovery' })
  if (error) authFail(error)
}

/** Same answer whether or not the email exists (no account enumeration). */
export async function sendPasswordReset(email: string, redirectTo: string): Promise<void> {
  const { error } = await client().auth.resetPasswordForEmail(email, { redirectTo })
  if (error) authFail(error)
}

export async function updatePassword(password: string): Promise<void> {
  const { error } = await client().auth.updateUser({ password })
  if (error) authFail(error)
}

/**
 * Recovery link of the email template (`?token_hash=…&type=recovery`): opens the recovery session.
 * Called on a button press, so a mail scanner that only fetches the link does not use it up.
 */
export async function verifyRecoveryToken(tokenHash: string): Promise<void> {
  const { error } = await client().auth.verifyOtp({ token_hash: tokenHash, type: 'recovery' })
  if (error) authFail(error)
}

export async function signOut(): Promise<void> {
  await forgetPushToken().catch(() => undefined) // while the session still exists
  await forgetSellData()
  forgetMemberships()
  forgetStockCache()
  await client().auth.signOut()
}

/**
 * Deletes the signed-in account for good (049), anonymous citizen included, then forgets what this device kept about it.
 * DataError('rejected'): owner_must_transfer, admin_account_protected, confirmation_required.
 */
export async function deleteMyAccount(): Promise<void> {
  const { error } = await client().rpc('delete_my_account', { p_confirm: 'DELETE' })
  if (error) failServer('deleteMyAccount', error)
  // The rows are gone on the server: what is left is only on this device.
  await writeLocal('outbox', [])
  await writeLocal('sales-outbox', [])
  await forgetSellData()
  forgetMemberships()
  forgetStockCache()
  for (const key of ['dawai-mode', 'dawai.reserve.name', 'dawai.reserve.phone', 'dawai-push-token', 'dawai-push-user'])
    window.localStorage.removeItem(key)
  await client().auth.signOut({ scope: 'local' })
}
