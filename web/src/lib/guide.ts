// Voice guidance for the camera screens (face and barcode).
// Order of preference for every instruction:
//   1. the recorded file /audio/guide/{lang}/{key}.mp3 (kept by the service worker once fetched),
//   2. speechSynthesis in the app's language,
//   3. the instruction written large on screen (always shown by the screens, whatever happens here).

/** Instructions that have a recorded file. */
export const GUIDE_FILES = [
  'face_closer',
  'face_farther',
  'face_center',
  'turn_right',
  'turn_left',
  'look_straight',
  'low_light',
  'hold_still',
  'uncover_face',
  'one_face',
  'success',
  'try_again',
  'barcode_closer',
  'barcode_steady',
  'barcode_done',
] as const
/** `blink` has no recording: speech, then text. */
export type GuideKey = (typeof GUIDE_FILES)[number] | 'blink'

const MIN_REPEAT_MS = 2000
const MUTE_KEY = 'dawai-guide-muted'
const SPEECH_LANG: Record<string, string> = { ar: 'ar-SA', fr: 'fr-FR', en: 'en-US' }

const blobs = new Map<string, Promise<string | null>>()
const lastSaid = new Map<GuideKey, number>()
let current: HTMLAudioElement | null = null
const listeners = new Set<() => void>()

export function isGuideMuted(): boolean {
  try {
    return localStorage.getItem(MUTE_KEY) === '1'
  } catch {
    return false
  }
}

export function setGuideMuted(muted: boolean): void {
  try {
    localStorage.setItem(MUTE_KEY, muted ? '1' : '0')
  } catch {
    // Storage unavailable: the choice lasts only until the page closes.
  }
  if (muted) stopGuide()
  listeners.forEach((fn) => fn())
}

export function subscribeGuideMuted(fn: () => void): () => void {
  listeners.add(fn)
  return () => listeners.delete(fn)
}

function load(lang: string, key: GuideKey): Promise<string | null> {
  if (key === 'blink') return Promise.resolve(null)
  const id = `${lang}/${key}`
  let pending = blobs.get(id)
  if (!pending) {
    pending = (async () => {
      try {
        const res = await fetch(`/audio/guide/${id}.mp3`)
        // A missing file may come back as index.html with status 200: check the type.
        if (!res.ok || !(res.headers.get('content-type') ?? '').startsWith('audio/')) return null
        return URL.createObjectURL(await res.blob())
      } catch {
        return null
      }
    })()
    blobs.set(id, pending)
  }
  return pending
}

/** Fetches the files of one language. Call it when a camera opens, never earlier. */
export function preloadGuide(lang: string): void {
  for (const key of GUIDE_FILES) void load(lang, key)
}

export function stopGuide(): void {
  current?.pause()
  current = null
  if ('speechSynthesis' in globalThis) globalThis.speechSynthesis.cancel()
}

/**
 * Says an instruction. `text` is the translated sentence (speech fallback). The same instruction is
 * not repeated within 2 seconds. Returns false when it was skipped. Never throws.
 */
export async function say(lang: string, key: GuideKey, text: string): Promise<boolean> {
  if (isGuideMuted()) return false
  const now = Date.now()
  if (now - (lastSaid.get(key) ?? 0) < MIN_REPEAT_MS) return false
  lastSaid.set(key, now)
  if (key === 'success' || key === 'barcode_done') {
    try {
      navigator.vibrate?.(60)
    } catch {
      // No vibration on this device.
    }
  }
  try {
    const url = await load(lang, key)
    stopGuide()
    if (url) {
      current = new Audio(url)
      await current.play()
      return true
    }
  } catch {
    // Autoplay blocked or decode error: try speech.
  }
  try {
    if ('speechSynthesis' in globalThis && text) {
      const speech = new SpeechSynthesisUtterance(text)
      speech.lang = SPEECH_LANG[lang] ?? lang
      globalThis.speechSynthesis.speak(speech)
      return true
    }
  } catch {
    // Silent: the text stays on screen.
  }
  return false
}
