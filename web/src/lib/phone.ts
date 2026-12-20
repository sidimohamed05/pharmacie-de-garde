// Mauritanian numbers (024): exactly 8 digits starting with 2, 3 or 4, stored as +222XXXXXXXX.
// The same rule is checked by the server (private.mr_phone); here it only helps while typing.

const EASTERN_DIGITS = /[\u0660-\u0669\u06F0-\u06F9]/g

export const PHONE_DIGITS = 8

/**
 * What the user typed or pasted → the local digits, never more than 8: Arabic-Indic digits converted,
 * spaces, dots and dashes removed, a leading +222 / 00222 (or 222 followed by 8 digits) dropped.
 * Typing a 9th digit changes nothing.
 */
export function localDigits(raw: string | null | undefined): string {
  const text = (raw ?? '').replace(EASTERN_DIGITS, (d) => String((d.charCodeAt(0) & 0xf) % 10)).trim()
  let digits = text.replace(/\D/g, '')
  if (text.startsWith('+') || digits.startsWith('00222')) {
    digits = digits.replace(/^00/, '')
    if (digits.startsWith('222')) digits = digits.slice(3)
  } else if (digits.startsWith('222') && digits.length === 11) {
    digits = digits.slice(3)
  }
  return digits.slice(0, PHONE_DIGITS)
}

export type PhoneProblem = 'start' | 'long' | 'short'

/** Why these local digits are not a Mauritanian number (null = fine or still empty). */
export function phoneProblem(local: string): PhoneProblem | null {
  if (local === '') return null
  if (!/^[234]/.test(local)) return 'start'
  if (local.length > 8) return 'long'
  if (local.length < 8) return 'short'
  return null
}

export function isMrPhone(local: string): boolean {
  return /^[234][0-9]{7}$/.test(local)
}

/** "22456789" → "+22222456789" (what the server stores). */
export function toE164(local: string): string {
  return `+222${local}`
}
