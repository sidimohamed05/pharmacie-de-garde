/*
 * Expiry dates (034). A box shows a month and a year: the batch expires on the LAST day of that month.
 * Days are 'YYYY-MM-DD' strings, compared as text (same as dates); Nouakchott = UTC all year.
 */

import { nouakchottToday } from './days.ts'

export const EXPIRY_SOON_MONTHS = 3
export type ExpiryState = 'expired' | 'soon' | 'ok'

const pad = (n: number) => String(n).padStart(2, '0')

/** Last day of a month: (2027, 2) → "2027-02-28". */
export function monthEnd(year: number, month: number): string {
  const day = new Date(Date.UTC(year, month, 0)).getUTCDate()
  return `${year}-${pad(month)}-${pad(day)}`
}

/** The last day of the month that is `months` months after today's month. */
export function monthEndIn(months: number, today: string = nouakchottToday()): string {
  const d = new Date(`${today.slice(0, 7)}-01T00:00:00Z`)
  d.setUTCMonth(d.getUTCMonth() + months)
  return monthEnd(d.getUTCFullYear(), d.getUTCMonth() + 1)
}

export function isMonthEnd(day: string): boolean {
  const [y, m] = day.split('-').map(Number)
  return day === monthEnd(y, m)
}

/** Today's date plus `months` months, for the « expiring soon » limit (same rule as the server). */
export function soonLimit(today: string = nouakchottToday(), months = EXPIRY_SOON_MONTHS): string {
  const d = new Date(`${today}T00:00:00Z`)
  const day = d.getUTCDate()
  d.setUTCDate(1)
  d.setUTCMonth(d.getUTCMonth() + months)
  const last = new Date(Date.UTC(d.getUTCFullYear(), d.getUTCMonth() + 1, 0)).getUTCDate()
  d.setUTCDate(Math.min(day, last))
  return d.toISOString().slice(0, 10)
}

export function expiryState(day: string, today: string = nouakchottToday()): ExpiryState {
  if (day < today) return 'expired'
  return day <= soonLimit(today) ? 'soon' : 'ok'
}

/** Why a value cannot be used for NEW boxes: a month already over. No date ('') is allowed (049). */
export function expiryProblem(value: string, today: string = nouakchottToday()): 'past' | null {
  if (!value) return null
  return value < today ? 'past' : null
}

const MIN_YEAR = 2000
const MAX_YEAR = 2100

function validDay(y: number, m: number, d: number): string | null {
  if (y < MIN_YEAR || y > MAX_YEAR || m < 1 || m > 12 || d < 1) return null
  return d > new Date(Date.UTC(y, m, 0)).getUTCDate() ? null : `${y}-${pad(m)}-${pad(d)}`
}

const year = (text: string) => (text.length === 2 ? 2000 + Number(text) : Number(text))

/**
 * An expiry date as written in a stock file: 2027-06-30, 30/06/2027, 30-06-27, 06/2027, 06/27, 2027-06,
 * Arabic-Indic digits, or an Excel date number. A month and year alone mean the last day of the month.
 * Anything else (including "N/A", "-") is null.
 */
export function parseExpiry(text: string): string | null {
  const s = text
    .replace(/[٠-٩]/g, (c) => String(c.charCodeAt(0) - 0x0660))
    .replace(/[۰-۹]/g, (c) => String(c.charCodeAt(0) - 0x06f0))
    .trim()
  let m = s.match(/^(\d{4})-(\d{1,2})-(\d{1,2})(?:[T ].*)?$/)
  if (m) return validDay(Number(m[1]), Number(m[2]), Number(m[3]))
  m = s.match(/^(\d{4})[-/.](\d{1,2})$/)
  if (m) return Number(m[2]) >= 1 && Number(m[2]) <= 12 && Number(m[1]) >= MIN_YEAR && Number(m[1]) <= MAX_YEAR ? monthEnd(Number(m[1]), Number(m[2])) : null
  m = s.match(/^(\d{1,2})[-/.](\d{1,2})[-/.](\d{4}|\d{2})$/)
  if (m) return validDay(year(m[3]), Number(m[2]), Number(m[1]))
  m = s.match(/^(\d{1,2})[-/.](\d{4}|\d{2})$/)
  if (m) {
    const y = year(m[2])
    return Number(m[1]) >= 1 && Number(m[1]) <= 12 && y >= MIN_YEAR && y <= MAX_YEAR ? monthEnd(y, Number(m[1])) : null
  }
  m = s.match(/^\d{5}$/)
  if (m) {
    const serial = Number(s)
    if (serial < 36526 || serial > 73050) return null // 2000 .. 2099
    return new Date(Date.UTC(1899, 11, 30) + serial * 86_400_000).toISOString().slice(0, 10)
  }
  return null
}

const latinDigits = (text: string) =>
  text.replace(/[٠-٩]/g, (c) => String(c.charCodeAt(0) - 0x0660)).replace(/[۰-۹]/g, (c) => String(c.charCodeAt(0) - 0x06f0))

const digitsOf = (text: string) => text.replace(/\D/g, '')

/**
 * The MM/YYYY input mask: digits only, the « / » put in after the month. `raw` is what the input holds after a
 * keystroke (cursor at `caret`), `previous` what it held before. Deleting never leaves a trailing « / », and
 * deleting the « / » itself takes the digit before it.
 */
export function maskExpiry(raw: string, previous: string, caret: number = raw.length): { text: string; caret: number } {
  const typed = latinDigits(raw)
  const deleting = raw.length < previous.length
  let digits = digitsOf(typed)
  let before = digitsOf(typed.slice(0, caret)).length
  if (deleting && digits === digitsOf(previous) && before > 0) {
    digits = digits.slice(0, before - 1) + digits.slice(before)
    before -= 1
  } else if (!deleting && /^\s*[1-9]\s*[-/.]/.test(typed)) {
    // « 6/ » is June.
    digits = `0${digits}`
    before += 1
  }
  digits = digits.slice(0, 6)
  const slash = digits.length > 2 || (digits.length === 2 && !deleting)
  const text = slash ? `${digits.slice(0, 2)}/${digits.slice(2)}` : digits
  const position = before >= digits.length ? text.length : before < 2 || (before === 2 && deleting) ? before : before + 1
  return { text, caret: position }
}

export type TypedExpiryProblem = 'incomplete' | 'month' | 'year'

/** What a masked MM/YYYY text says: the last day of the month, or why it is not a date yet. */
export function typedExpiry(text: string, today: string = nouakchottToday()): { day: string; problem: TypedExpiryProblem | null } {
  const [month = '', year = ''] = text.split('/')
  const bad = (problem: TypedExpiryProblem) => ({ day: '', problem })
  if (month.length === 2 && (Number(month) < 1 || Number(month) > 12)) return bad('month')
  if (month.length !== 2 || year.length !== 4) return bad('incomplete')
  if (Number(year) < Number(today.slice(0, 4)) || Number(year) > MAX_YEAR) return bad('year')
  return { day: monthEnd(Number(year), Number(month)), problem: null }
}
