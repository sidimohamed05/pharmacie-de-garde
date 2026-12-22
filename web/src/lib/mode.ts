import { isNativeApp } from './native'
import { readStorage, writeStorage } from './storage'

/**
 * The « mode » last used on this device: citizen or pharmacist. A pharmacist who closes the app and opens
 * it again lands on /pro instead of the citizen home (see LaunchRedirect). Kept in localStorage, which the
 * Android web view and an installed PWA both keep between launches.
 */
export type AppMode = 'citizen' | 'pro'

const KEY = 'dawai-mode'

export const getMode = (): AppMode => (readStorage(KEY) === 'pro' ? 'pro' : 'citizen')
export const setMode = (mode: AppMode): void => writeStorage(KEY, mode)

/** The Android app or an installed PWA (not a tab: a shared link to « / » must stay the citizen home). */
export function isInstalledApp(): boolean {
  return (
    isNativeApp ||
    window.matchMedia?.('(display-mode: standalone)').matches === true ||
    (navigator as { standalone?: boolean }).standalone === true
  )
}
