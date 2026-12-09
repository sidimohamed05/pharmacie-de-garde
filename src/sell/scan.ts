/**
 * Scanned text → barcode as stored in the catalog.
 * - GS1 DataMatrix on medicine boxes: "01" + GTIN-14 (+ batch, expiry…) → the GTIN.
 * - A GTIN-14 starting with 0 is the EAN-13 printed under the bars.
 */
export function normalizeBarcode(raw: string): string {
  // Remove spaces and GS1 group separators; drop a symbology prefix like "]d2".
  const GS = String.fromCharCode(29) // GS1 group separator
  const text = raw.split(GS).join('').replace(/\s/g, '').replace(/^\][A-Za-z]\d/, '')
  const gs1 = text.match(/^01(\d{14})/)
  const digits = gs1 ? gs1[1] : text
  if (/^\d{14}$/.test(digits) && digits.startsWith('0')) return digits.slice(1)
  return digits
}

/** Same rule as private.valid_barcode (006). */
export function isValidBarcode(code: string): boolean {
  return /^[0-9A-Za-z-]{4,64}$/.test(code)
}

let audio: AudioContext | null = null

/** Short vibration and beep after a successful scan, when the device allows it. Never throws. */
export function scanFeedback(): void {
  try {
    navigator.vibrate?.(60)
  } catch {
    // Not supported (iPhone): ignore.
  }
  try {
    audio ??= new AudioContext()
    const osc = audio.createOscillator()
    const gain = audio.createGain()
    osc.type = 'sine'
    osc.frequency.value = 1320
    gain.gain.setValueAtTime(0.15, audio.currentTime)
    gain.gain.exponentialRampToValueAtTime(0.001, audio.currentTime + 0.12)
    osc.connect(gain).connect(audio.destination)
    osc.start()
    osc.stop(audio.currentTime + 0.12)
  } catch {
    // Audio blocked: stay silent.
  }
}

/** Unlocks the beep on iPhone (an AudioContext must be resumed inside a user gesture). */
export function unlockFeedback(): void {
  try {
    audio ??= new AudioContext()
    void audio.resume()
  } catch {
    // ignore
  }
}
