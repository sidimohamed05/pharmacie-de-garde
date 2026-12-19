// Short two-note alert (new reservation request, reservation accepted). Generated with
// WebAudio: no file to load. Browsers allow sound only after the user touched the page once:
// unlockChime() is called on the first touch / click / key press.

let audio: AudioContext | null = null

function context(): AudioContext | null {
  try {
    audio ??= new AudioContext()
    return audio
  } catch {
    return null
  }
}

/** True once the browser allows sound on this page. */
export function chimeReady(): boolean {
  return audio?.state === 'running'
}

/** Call inside a user gesture (iPhone needs it to resume the audio). Never throws. */
export function unlockChime(): void {
  void context()?.resume().catch(() => {})
}

/** Plays the alert and vibrates when the device allows it. Never throws. */
export function playChime(): void {
  try {
    navigator.vibrate?.([120, 80, 120])
  } catch {
    // Not supported (iPhone): ignore.
  }
  const ctx = context()
  if (!ctx || ctx.state !== 'running') return
  try {
    const notes = [880, 1318.5] // A5 then E6
    notes.forEach((frequency, i) => {
      const start = ctx.currentTime + i * 0.18
      const osc = ctx.createOscillator()
      const gain = ctx.createGain()
      osc.type = 'sine'
      osc.frequency.value = frequency
      gain.gain.setValueAtTime(0.0001, start)
      gain.gain.exponentialRampToValueAtTime(0.25, start + 0.02)
      gain.gain.exponentialRampToValueAtTime(0.0001, start + 0.35)
      osc.connect(gain).connect(ctx.destination)
      osc.start(start)
      osc.stop(start + 0.36)
    })
  } catch {
    // Audio blocked: stay silent.
  }
}
