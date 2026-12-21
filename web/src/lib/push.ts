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
    // Same ids as the « channel » sent by send-push. Reservations ring like a call; the rest is normal.
    await push.createChannel({ id: 'reservations', name: 'الحجوزات', importance: 5, visibility: 1, sound: 'default' }).catch(() => undefined)
    await push.createChannel({ id: 'general', name: 'دوائي', importance: 3, visibility: 1 }).catch(() => undefined)
    await push.addListener('registration', ({ value }) => {
      registerPushToken(value, currentLang).catch((error: unknown) => console.warn('[push] token not saved', error))
    })
    await push.addListener('registrationError', (error) => console.warn('[push] registration', error))
  }
  await push.register() // Firebase answers through the « registration » listener (also when the token changes)
  return true
}

/** A tap on a notification opens its page (only pages of the app: send-push writes relative links). */
export async function listenPushTaps(open: (url: string) => void): Promise<void> {
  if (!pushAvailable) return
  await (await load()).addListener('pushNotificationActionPerformed', ({ notification }) => {
    const url = (notification.data as { url?: unknown } | undefined)?.url
    if (typeof url === 'string' && /^\/[a-z0-9/_-]*$/i.test(url)) open(url)
  })
}
