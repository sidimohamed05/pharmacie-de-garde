import type { PushNotificationsPlugin } from '@capacitor/push-notifications'
import { registerPushToken, type PushLang } from '../data'
import { isNativeApp } from './native'

/**
 * Notifications of the Android app (Firebase). Off on the site, and in an APK built without
 * google-services.json (VITE_PUSH_ENABLED unset): there, asking Firebase for a token would crash the app.
 * The plugin is loaded on demand: the site never downloads it.
 */
export const pushAvailable = isNativeApp && import.meta.env.VITE_PUSH_ENABLED === '1'

let plugin: Promise<PushNotificationsPlugin> | null = null
const load = () => (plugin ??= import('@capacitor/push-notifications').then((m) => m.PushNotifications))

export type PushPermission = 'granted' | 'denied' | 'prompt'

export async function pushPermission(): Promise<PushPermission> {
  if (!pushAvailable) return 'denied'
  const { receive } = await (await load()).checkPermissions()
  return receive === 'granted' ? 'granted' : receive === 'denied' ? 'denied' : 'prompt'
}

let listening = false
let currentLang: PushLang = 'ar'

/**
 * Registers this device for the signed-in account. `ask`: show Android's permission question
 * (only after the person tapped « enable »). Returns whether notifications are on.
 */
export async function enablePush(lang: PushLang, ask: boolean): Promise<boolean> {
  if (!pushAvailable) return false
  currentLang = lang
  const push = await load()
  let { receive } = await push.checkPermissions()
  if (receive !== 'granted' && ask) receive = (await push.requestPermissions()).receive
  if (receive !== 'granted') return false
  if (!listening) {
    listening = true
    await push.addListener('registration', ({ value }) => {
      registerPushToken(value, currentLang).catch((error: unknown) => console.warn('[push] token not saved', error))
    })
    await push.addListener('registrationError', (error) => console.warn('[push] registration', error))
  }
  await push.register() // Firebase answers through the « registration » listener (also when the token changes)
  return true
}

/** Same ids as the `channel` sent by send-push (messages.ts) and the manifest's default channel. */
export const CHANNEL_BOOKINGS = 'dawai_bookings'
export const CHANNEL_GENERAL = 'dawai_general'
// Channels created before 2026-12-22 (importance not shown as a pop-up on Samsung). Android never lets an
// app change a channel once created, so the new ones have new ids and the old ones are removed.
const OLD_CHANNELS = ['reservations', 'general']

/**
 * Android notification channels, created at every start of the app (creating an existing one changes
 * nothing), before any permission question: a notification that arrives for a missing channel is shown
 * on Firebase's default one, with a sound but no pop-up. Bookings: importance 5 (HIGH, heads-up), sound,
 * vibration, shown on the lock screen.
 */
export async function setupPushChannels(): Promise<void> {
  if (!pushAvailable) return
  const push = await load()
  await Promise.all(OLD_CHANNELS.map((id) => push.deleteChannel({ id }).catch(() => undefined)))
  await push
    .createChannel({
      id: CHANNEL_BOOKINGS,
      name: 'الحجوزات الجديدة',
      description: 'تنبيه فوري عند وصول حجز جديد إلى صيدليتك',
      importance: 5,
      visibility: 1,
      sound: 'default',
      vibration: true,
      lights: true,
    })
    .catch((error: unknown) => console.warn('[push] channel', error))
  await push
    .createChannel({
      id: CHANNEL_GENERAL,
      name: 'إشعارات دوائي',
      description: 'حالة حجوزاتك وتنبيهات الاشتراك',
      importance: 4,
      visibility: 1,
      sound: 'default',
      vibration: true,
    })
    .catch((error: unknown) => console.warn('[push] channel', error))
}

/** A tap on a notification opens its page (only pages of the app: send-push writes relative links). */
export async function listenPushTaps(open: (url: string) => void): Promise<void> {
  if (!pushAvailable) return
  await (await load()).addListener('pushNotificationActionPerformed', ({ notification }) => {
    const url = (notification.data as { url?: unknown } | undefined)?.url
    if (typeof url === 'string' && /^\/[a-z0-9/_-]*$/i.test(url)) open(url)
  })
}
