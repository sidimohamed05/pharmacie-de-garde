// Voice cues recorded by hand, served from public/audio/{lang}/{name}.{ext}.
// A missing file is silently ignored (no error, no speechSynthesis fallback).

export const CUES = ['look', 'right', 'left', 'blink', 'success', 'retry'] as const
export type Cue = (typeof CUES)[number]

// Tried in this order. mp3 and m4a (AAC) play everywhere, including iPhone.
const FORMATS = ['mp3', 'm4a', 'wav', 'ogg'] as const

const resolved = new Map<string, Promise<string | null>>()
let current: HTMLAudioElement | null = null

async function exists(url: string): Promise<boolean> {
  try {
    const res = await fetch(url, { method: 'HEAD' })
    // The dev server / SPA rewrite answers 200 + index.html for missing files: check the type.
    return res.ok && (res.headers.get('content-type') ?? '').startsWith('audio/')
  } catch {
    return false
  }
}

function resolveCue(lang: string, cue: Cue): Promise<string | null> {
  const key = `${lang}/${cue}`
  let pending = resolved.get(key)
  if (!pending) {
    pending = (async () => {
      for (const ext of FORMATS) {
        const url = `/audio/${lang}/${cue}.${ext}`
        if (await exists(url)) return url
      }
      return null
    })()
    resolved.set(key, pending)
  }
  return pending
}

/** Looks up every cue of a language ahead of time so playback starts without delay. */
export function preloadCues(lang: string): void {
  for (const cue of CUES) void resolveCue(lang, cue)
}

/** Plays a cue, interrupting the previous one. Never throws. */
export async function playCue(lang: string, cue: Cue): Promise<void> {
  const url = await resolveCue(lang, cue)
  if (!url) return
  try {
    current?.pause()
    current = new Audio(url)
    await current.play()
  } catch {
    // Autoplay blocked or decode error: stay silent.
  }
}
