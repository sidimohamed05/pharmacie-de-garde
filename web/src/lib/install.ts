import { useSyncExternalStore } from 'react'
import { isNativeApp } from './native'
import { readStorage, writeStorage } from './storage'

// « Install Dawaï on your phone » (PWA).
// The card is shown only once we KNOW the app is not installed (no flash), and then it stays:
//   installed = display-mode standalone, or `appinstalled` seen on this browser (localStorage),
//   or navigator.getInstalledRelatedApps() lists it (manifest related_applications, Chrome Android).
// Android/Chrome: one tap opens the browser's install window (beforeinstallprompt, kept from startup);
// before that event arrives, or on iPhone, the tap explains the manual steps.

type InstallPromptEvent = Event & { prompt: () => Promise<void>; userChoice: Promise<{ outcome: 'accepted' | 'dismissed' }> }

const INSTALLED_KEY = 'dawai.installed'
const COLLAPSED_KEY = 'dawai.install.collapsed'
const RELATED_APPS_TIMEOUT_MS = 1500

type Status = 'checking' | 'installed' | 'not_installed'
let status: Status = 'checking'
let deferred: InstallPromptEvent | null = null
let collapsed = readStorage(COLLAPSED_KEY) === '1'
let version = 0
const listeners = new Set<() => void>()
const emit = () => {
  version += 1
  listeners.forEach((l) => l())
}

function isStandalone(): boolean {
  return window.matchMedia?.('(display-mode: standalone)').matches || (navigator as { standalone?: boolean }).standalone === true
}

export function isIos(): boolean {
  const ua = navigator.userAgent
  // iPadOS presents itself as a Mac with a touch screen.
  return /iphone|ipad|ipod/i.test(ua) || (/macintosh/i.test(ua) && navigator.maxTouchPoints > 1)
}

function isAndroid(): boolean {
  return /android/i.test(navigator.userAgent)
}

function markInstalled() {
  writeStorage(INSTALLED_KEY, '1')
  status = 'installed'
  deferred = null
  emit()
}

/** Is the app installed? Resolves within RELATED_APPS_TIMEOUT_MS at most. */
async function detectInstalled(): Promise<boolean> {
  if (isStandalone() || readStorage(INSTALLED_KEY) === '1') return true
  const nav = navigator as { getInstalledRelatedApps?: () => Promise<unknown[]> }
  if (!nav.getInstalledRelatedApps) return false
  try {
    const apps = await Promise.race([
      nav.getInstalledRelatedApps(),
      new Promise<unknown[]>((resolve) => window.setTimeout(() => resolve([]), RELATED_APPS_TIMEOUT_MS)),
    ])
    return apps.length > 0
  } catch {
    return false
  }
}

/** Call once, as early as possible (main.tsx). */
export function listenForInstall(): void {
  if (isNativeApp) {
    status = 'installed' // the Android app: nothing to install
    emit()
    return
  }
  window.addEventListener('beforeinstallprompt', (event) => {
    event.preventDefault() // no mini-infobar: our card offers it
    deferred = event as InstallPromptEvent
    emit()
  })
  window.addEventListener('appinstalled', markInstalled)
  window.matchMedia?.('(display-mode: standalone)').addEventListener?.('change', (e) => {
    if (e.matches) markInstalled()
  })
  void detectInstalled().then((installed) => {
    if (installed) {
      if (isStandalone()) writeStorage(INSTALLED_KEY, '1')
      status = 'installed'
    } else if (status === 'checking') {
      status = 'not_installed'
    }
    emit()
  })
}

export type InstallOffer = {
  /**
   * null: show nothing (still checking, installed, or a computer browser that cannot install).
   * prompt: one tap opens the install window; ios / android: the tap shows the manual steps.
   */
  kind: 'prompt' | 'ios' | 'android' | null
  /** « Later »: the card shrinks to a small icon (it never disappears while not installed). */
  collapsed: boolean
  install: () => Promise<void>
  setCollapsed: (value: boolean) => void
}

const subscribe = (l: () => void) => {
  listeners.add(l)
  return () => listeners.delete(l)
}

export function useInstallOffer(): InstallOffer {
  useSyncExternalStore(subscribe, () => version)
  const kind =
    status !== 'not_installed' ? null : deferred ? 'prompt' : isIos() ? 'ios' : isAndroid() ? 'android' : null
  return {
    kind,
    collapsed,
    install: async () => {
      const event = deferred
      if (!event) return
      await event.prompt()
      const { outcome } = await event.userChoice
      // The event can be used once; Chrome sends a new one later if it was refused.
      deferred = null
      if (outcome === 'accepted') markInstalled()
      else emit()
    },
    setCollapsed: (value) => {
      collapsed = value
      writeStorage(COLLAPSED_KEY, value ? '1' : '0')
      emit()
    },
  }
}
