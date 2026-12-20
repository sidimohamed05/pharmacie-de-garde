import type { Session } from '@supabase/supabase-js'
import { client } from './client'
import { DataError, type Unsubscribe } from './types'

/*
 * Pharmacist accounts (Supabase Auth: email + confirmation + password reset).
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

export async function signIn(email: string, password: string): Promise<void> {
  const { error } = await client().auth.signInWithPassword({ email, password })
  if (error) authFail(error)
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
}): Promise<{ signedIn: boolean; alreadyRegistered: boolean }> {
  const { data, error } = await client().auth.signUp({
    email: input.email,
    password: input.password,
    options: { data: { full_name: input.fullName }, emailRedirectTo: input.redirectTo },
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

/** Same answer whether or not the email exists (no account enumeration). */
export async function sendPasswordReset(email: string, redirectTo: string): Promise<void> {
  const { error } = await client().auth.resetPasswordForEmail(email, { redirectTo })
  if (error) authFail(error)
}

export async function updatePassword(password: string): Promise<void> {
  const { error } = await client().auth.updateUser({ password })
  if (error) authFail(error)
}

export async function signOut(): Promise<void> {
  await client().auth.signOut()
}
