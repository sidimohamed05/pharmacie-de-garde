import { readStorage, writeStorage } from '../lib/storage'
import { client, failServer } from './client'

/*
 * Devices that receive notifications (032). Android app only; the token comes from Firebase.
 * The token of this device, and the account it was saved for, are kept here: signing out forgets
 * the token on the server, and the settings page can tell whether this phone is registered.
 */

const TOKEN_KEY = 'dawai-push-token'
const USER_KEY = 'dawai-push-user'

export type PushLang = 'ar' | 'fr' | 'en'

async function currentUserId(): Promise<string | null> {
  const { data } = await client().auth.getSession()
  return data.session?.user.id ?? null
}

/** This device receives the notifications of the signed-in account (pharmacist, or anonymous citizen). */
export async function registerPushToken(token: string, lang: PushLang): Promise<void> {
  const user = await currentUserId()
  if (!user) failServer('registerPushToken', { message: 'not_authenticated' })
  const { error } = await client().rpc('register_push_token', { p_token: token, p_lang: lang })
  if (error) failServer('registerPushToken', error)
  writeStorage(TOKEN_KEY, token)
  writeStorage(USER_KEY, user)
}

/** Whether this device's token was saved on the server for the account signed in now. */
export async function isPushTokenSaved(): Promise<boolean> {
  if (!readStorage(TOKEN_KEY)) return false
  const user = await currentUserId()
  return user !== null && readStorage(USER_KEY) === user
}

/** Before signing out: this device stops receiving the notifications of this account. Never fails. */
export async function forgetPushToken(): Promise<void> {
  const token = readStorage(TOKEN_KEY)
  if (!token) return
  const { error } = await client().rpc('unregister_push_token', { p_token: token })
  if (error) console.warn('[data:forgetPushToken]', error)
  try {
    window.localStorage.removeItem(TOKEN_KEY)
    window.localStorage.removeItem(USER_KEY)
  } catch {
    // storage disabled: nothing kept anyway
  }
}
