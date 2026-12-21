import { Capacitor } from '@capacitor/core'

/** True inside the Android app (Capacitor), false on the site (Vercel, local). */
export const isNativeApp = Capacitor.isNativePlatform()

/** The public site. Email links (Supabase) and shared links always point here, never to the app's https://localhost. */
export const SITE_URL = (import.meta.env.VITE_PUBLIC_SITE_URL || 'https://dawai-mr.vercel.app').replace(/\/+$/, '')

/** Absolute link to a page, valid outside this device: the site in the app, the current origin on the web. */
export function publicUrl(path: string): string {
  return `${isNativeApp ? SITE_URL : window.location.origin}${path}`
}
