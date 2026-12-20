import { useSyncExternalStore } from 'react'
import { readStorage, writeStorage } from './storage'

// « Install Dawaï on your phone » (PWA). Android / Chrome: the browser's own install window, kept
// from `beforeinstallprompt` (it may fire before React starts: listen from main.tsx).
// iPhone / Safari: no such event, the card explains Share → « Add to Home Screen ».

type InstallPromptEvent = Event & { prompt: () => Promise<void>; userChoice: Promise<{ outcome: 'accepted' | 'dismissed' }> }

const DISMISSED_KEY = 'dawai.install.dismissedAt'
const HIDE_FOR_MS = 7 * 24 * 60 * 60 * 1000 // a closed card does not come back for 7 days

let deferred: InstallPromptEvent | null = null
let installed = false
let version = 0
const listeners = new Set<() => void>()
const emit = () => {
  version += 1
  listeners.forEach((l) => l())
}

function isStandalone(): boolean {
  return window.matchMedia?.('(display-mode: standalone)').matches || (navigator as { standalone?: boolean }).standalone === true
}

function isIos(): boolean {
  const ua = navigator.userAgent
  // iPadOS presents itself as a Mac with a touch screen.
  return /iphone|ipad|ipod/i.test(ua) || (/macintosh/i.test(ua) && navigator.maxTouchPoints > 1)
}

/** Call once, as early as possible (main.tsx). */
export function listenForInstall(): void {
  installed = isStandalone()
  window.addEventListener('beforeinstallprompt', (event) => {
    event.preventDefault() // no mini-infobar: our card offers it
    deferred = event as InstallPromptEvent
    emit()
  })
  window.addEventListener('appinstalled', () => {
    installed = true
    deferred = null
    emit()
  })
  window.matchMedia?.('(display-mode: standalone)').addEventListener?.('change', (e) => {
    installed = e.matches
    emit()
  })
}

function dismissedRecently(): boolean {
  const at = Number(readStorage(DISMISSED_KEY))
  return Number.isFinite(at) && at > 0 && Date.now() - at < HIDE_FOR_MS
}

export type InstallOffer = {
  /** prompt: the browser can install in one tap; ios: show the Share steps; null: show nothing. */
  kind: 'prompt' | 'ios' | null
  install: () => Promise<void>
  dismiss: () => void
}

const subscribe = (l: () => void) => {
  listeners.add(l)
  return () => listeners.delete(l)
}

export function useInstallOffer(): InstallOffer {
  useSyncExternalStore(subscribe, () => version)
  const kind = installed || dismissedRecently() ? null : deferred ? 'prompt' : isIos() ? 'ios' : null
  return {
    kind,
    install: async () => {
      const event = deferred
      if (!event) return
      await event.prompt()
      const { outcome } = await event.userChoice
      // The event can be used once; Chrome sends a new one later if it was refused.
      deferred = null
      if (outcome === 'accepted') installed = true
      emit()
    },
    dismiss: () => {
      writeStorage(DISMISSED_KEY, String(Date.now()))
      emit()
    },
  }
}
