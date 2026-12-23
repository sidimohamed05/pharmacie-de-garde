import { registerPlugin } from '@capacitor/core'
import type { PushNotificationsPlugin } from '@capacitor/push-notifications'
import { DataError, isPushTokenSaved, registerPushToken, type PushLang } from '../data'
import { readStorage, writeStorage } from './storage'
import { isNativeApp } from './native'
import { rememberActivePharmacy } from '../pro/membership'

/**
 * Notifications of the Android app (Firebase). Off on the site, and in an APK built without
 * google-services.json (VITE_PUSH_ENABLED unset): there, asking Firebase for a token would crash the app.
 * The plugin is loaded on demand: the site never downloads it.
 */
export const pushAvailable = isNativeApp && import.meta.env.VITE_PUSH_ENABLED === '1'

let plugin: Promise<typeof import('@capacitor/push-notifications')> | null = null
/**
 * The plugin, wrapped in an object. NEVER resolve a promise with a Capacitor plugin itself (`.then((m) =>
 * m.PushNotifications)`, `return plugin` from an async function): its proxy answers every property, `then`
 * included, so the promise calls a native method « then » that never answers, and everything waits forever
 * (build #17: « checking… » with no end).
 */
async function load(): Promise<{ push: PushNotificationsPlugin }> {
  const module = await (plugin ??= import('@capacitor/push-notifications'))
  return { push: module.PushNotifications }
}

/* ---- Native calls never wait forever ---- */

/** A native step that did not answer: checkPermissions, requestPermissions, register, registration (the event). */
export type PushStep = 'checkPermissions' | 'requestPermissions' | 'register' | 'registration'

/** Thrown when a native step does not answer in time; `step` names it exactly. */
export class PushNoAnswerError extends Error {
  readonly step: PushStep
  constructor(step: PushStep) {
    super(`no answer from ${step}`)
    this.step = step
    this.name = 'PushNoAnswerError'
  }
}

export const NATIVE_TIMEOUT_MS = 8_000
/** Android's question waits for the person: longer, so that reading it is not reported as « no answer ». */
const QUESTION_TIMEOUT_MS = 60_000

function answerWithin<T>(call: Promise<T>, step: PushStep, ms = NATIVE_TIMEOUT_MS): Promise<T> {
  let timer: ReturnType<typeof setTimeout> | undefined
  const late = new Promise<never>((_, reject) => {
    timer = setTimeout(() => reject(new PushNoAnswerError(step)), ms)
  })
  return Promise.race([call, late]).finally(() => clearTimeout(timer))
}

export type PushPermission = 'granted' | 'denied' | 'prompt'

export async function pushPermission(): Promise<PushPermission> {
  if (!pushAvailable) return 'denied'
  const { push } = await load()
  const { receive } = await answerWithin(push.checkPermissions(), 'checkPermissions')
  return receive === 'granted' ? 'granted' : receive === 'denied' ? 'denied' : 'prompt'
}

/* ---- Last registration error, kept so that the settings page shows it (also after a silent attempt). ---- */

const ERROR_KEY = 'dawai-push-error'
const watchers = new Set<() => void>()

/** Called whenever the registration of this device changes (saved, failed). Returns a stop function. */
export function onPushChange(listener: () => void): () => void {
  watchers.add(listener)
  return () => void watchers.delete(listener)
}

export function lastPushError(): string | null {
  return readStorage(ERROR_KEY) || null
}

function setPushError(message: string | null): void {
  if (message) console.warn('[push]', message)
  writeStorage(ERROR_KEY, message ?? '')
  for (const listener of watchers) listener()
}

/** The real reason, readable: server code (e.g. not_authenticated), Firebase message, or network error. */
function describe(error: unknown): string {
  if (error instanceof DataError) {
    const cause = (error.cause as { message?: unknown } | undefined)?.message
    return error.message !== error.code ? error.message : typeof cause === 'string' && cause ? `${error.code}: ${cause}` : error.code
  }
  if (error instanceof Error) return error.message || error.name
  const message = (error as { message?: unknown; error?: unknown } | null)?.message ?? (error as { error?: unknown } | null)?.error
  return typeof message === 'string' && message ? message : String(error)
}

/* ---- Registration ---- */

let listening = false
let currentLang: PushLang = 'ar'
let pending: { resolve: () => void; reject: (error: unknown) => void } | null = null
/** Errors already kept by a listener (not kept twice by enablePush). */
const recorded = new WeakSet<object>()
const SUPERSEDED = 'superseded'

async function listen(push: PushNotificationsPlugin): Promise<void> {
  if (listening) return
  listening = true
  // Firebase answers here after register(), and again whenever it changes the token.
  await push.addListener('registration', ({ value }) => {
    const waiting = pending
    pending = null
    registerPushToken(value, currentLang).then(
      () => {
        setPushError(null)
        waiting?.resolve()
      },
      (error: unknown) => {
        setPushError(`register_push_token: ${describe(error)}`)
        if (error instanceof Error) recorded.add(error)
        waiting?.reject(error)
      },
    )
  })
  await push.addListener('registrationError', (error) => {
    const waiting = pending
    pending = null
    setPushError(`Firebase: ${describe(error)}`)
    const failure = new Error(describe(error))
    recorded.add(failure)
    waiting?.reject(failure)
  })
}

/**
 * Registers this device for the signed-in account. `ask`: show Android's permission question
 * (only after the person tapped « enable »). Waits until the token is saved on the server.
 * Returns false when the permission is not given; throws (and keeps the reason) when registration fails.
 */
export async function enablePush(lang: PushLang, ask: boolean): Promise<boolean> {
  if (!pushAvailable) return false
  currentLang = lang
  try {
    const { push } = await load()
    let { receive } = await answerWithin(push.checkPermissions(), 'checkPermissions')
    if (receive !== 'granted' && ask) {
      receive = (await answerWithin(push.requestPermissions(), 'requestPermissions', QUESTION_TIMEOUT_MS)).receive
    }
    if (receive !== 'granted') {
      for (const listener of watchers) listener()
      return false
    }
    await listen(push)
    const saved = new Promise<void>((resolve, reject) => {
      pending?.reject(new Error(SUPERSEDED))
      pending = { resolve, reject }
      setTimeout(() => {
        if (pending?.resolve !== resolve) return
        pending = null
        reject(new PushNoAnswerError('registration'))
      }, NATIVE_TIMEOUT_MS)
    })
    saved.catch(() => undefined) // read below; never an unhandled rejection while register() runs
    await answerWithin(push.register(), 'register')
    await saved
    return true
  } catch (error) {
    const known = error instanceof Error && (recorded.has(error) || error.message === SUPERSEDED)
    if (!known) setPushError(error instanceof PushNoAnswerError ? `no answer: ${error.step}` : describe(error))
    throw error
  }
}

export type PushState =
  | { kind: 'unavailable' } // the site, or an APK built without Firebase
  | { kind: 'denied' }
  | { kind: 'prompt' } // never asked (or asked once): « enable » shows Android's question
  | { kind: 'granted'; registered: boolean }

/** The real state of this phone: permission, and whether its token is saved for this account. */
export async function pushState(): Promise<PushState> {
  if (!pushAvailable) return { kind: 'unavailable' }
  const permission = await pushPermission()
  if (permission !== 'granted') return { kind: permission }
  return { kind: 'granted', registered: await isPushTokenSaved() }
}

/** Native helper of this app (MainActivity registers AppSettingsPlugin). */
const appSettings = registerPlugin<{ openNotifications(): Promise<void> }>('DawaiSettings')

/** Opens Android's notification settings of this app (where a refused permission can be given back). */
export async function openNotificationSettings(): Promise<void> {
  if (isNativeApp) await appSettings.openNotifications()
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
  const { push } = await load()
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
  const { push } = await load()
  await push.addListener('pushNotificationActionPerformed', ({ notification }) => {
    const data = notification.data as { url?: unknown; pharmacy_id?: unknown } | undefined
    const url = data?.url
    // The notice names a pharmacy: work in that one when the page opens (037).
    if (typeof data?.pharmacy_id === 'string' && /^[0-9a-f-]{36}$/i.test(data.pharmacy_id)) rememberActivePharmacy(data.pharmacy_id)
    if (typeof url === 'string' && /^\/[a-z0-9/_-]*$/i.test(url)) open(url)
  })
}
