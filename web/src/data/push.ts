import { readStorage, writeStorage } from '../lib/storage'
import { client, failServer } from './client'

/*
 * Devices that receive notifications (032). Android app only; the token comes from Firebase.
 * The token of this device is kept here so that signing out can forget it on the server.
 */

const TOKEN_KEY = 'dawai-push-token'

export type PushLang = 'ar' | 'fr' | 'en'

/** This device receives the notifications of the signed-in account (pharmacist, or anonymous citizen). */
export async function registerPushToken(token: string, lang: PushLang): Promise<void> {
  const { error } = await client().rpc('register_push_token', { p_token: token, p_lang: lang })
  if (error) failServer('registerPushToken', error)
  writeStorage(TOKEN_KEY, token)
}

/** Before signing out: this device stops receiving the notifications of this account. Never fails. */
export async function forgetPushToken(): Promise<void> {
  const token = readStorage(TOKEN_KEY)
  if (!token) return
  const { error } = await client().rpc('unregister_push_token', { p_token: token })
  if (error) console.warn('[data:forgetPushToken]', error)
  try {
    window.localStorage.removeItem(TOKEN_KEY)
  } catch {
    // storage disabled: nothing kept anyway
  }
}
