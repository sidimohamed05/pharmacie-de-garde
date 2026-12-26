/**
 * Scanned text → the code as the dictionary stores it. SAME RULE as private.normalize_barcode (045, SQL):
 * - GS1 DataMatrix on medicine boxes: "01" + GTIN-14 (+ expiry, batch…) → the GTIN, brackets and separators ignored.
 * - A GTIN-14 starting with 0 is the EAN-13 printed under the bars (CIP13); a 12-digit UPC-A gets a leading 0.
 * - Spaces and the symbology prefix ("]d2") are dropped; letters are upper-cased.
 * Returns '' when nothing usable is left.
 */
export function normalizeBarcode(raw: string): string {
  const GS = String.fromCharCode(29) // GS1 group separator (FNC1)
  let v = raw.split(GS).join('').replace(/\s/g, '').replace(/^\][A-Za-z]\d/, '')
  v = v.replace(/[()]/g, '')
  if (/^01\d{14}/.test(v)) v = v.slice(2, 16)
  if (/^\d+$/.test(v)) {
    if (v.length === 14 && v.startsWith('0')) v = v.slice(1)
    else if (v.length === 12) v = '0' + v
  }
  v = v.toUpperCase()
  return /^[0-9A-Z-]{4,64}$/.test(v) ? v : ''
}

/*
 * Text typed in a search box: a scanner's output, or a name? A name can be « DOLI » or « B12 », so a code needs
 * digits (isValidBarcode alone accepts any word).
 */
/** Six digits or more at the start (with a symbology prefix or a GS1 bracket): a code. */
export const startsAsCode = (text: string): boolean => /^(\][A-Za-z]\d)?\(?\d{6}/.test(text)
/** Letters and digits with four digits in a row: looked up as a code when it matches no name. */
export const couldBeCode = (text: string): boolean => /^[0-9A-Za-z-]*\d{4}[0-9A-Za-z-]*$/.test(text)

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
