import { fold } from '../../lib/search.ts'

/** Same rule as private.clean_text (009); also removes the invisible marks of Excel and Word. */
export function cleanText(text: string): string {
  return text
    .replace(/[\u200b-\u200f\u202a-\u202e\u2066-\u2069\ufeff\u00ad]/g, '')
    .replace(/\s+/g, ' ')
    .trim()
}

/** Text compared without case, accents, punctuation or Arabic spelling variants. */
export function normalize(text: string): string {
  return fold(text)
    .replace(/[أإآٱ]/g, 'ا')
    .replace(/ة/g, 'ه')
    .replace(/ى/g, 'ي')
    .replace(/ـ/g, '')
    .replace(/[^\p{L}\p{N}]+/gu, ' ')
    .trim()
}

/** ١٢٣ and ۱۲۳ → 123 */
export function latinDigits(text: string): string {
  return text
    .replace(/[٠-٩]/g, (d) => String(d.charCodeAt(0) - 0x0660))
    .replace(/[۰-۹]/g, (d) => String(d.charCodeAt(0) - 0x06f0))
}

/** "3.400935955838E12" → "3400935955838" (Excel stores some long numbers this way). */
export function plainNumber(text: string): string {
  const m = text.match(/^(\d)(?:[.,](\d+))?E\+?(\d{1,2})$/i)
  if (!m) return text
  const decimals = m[2] ?? ''
  const exponent = Number(m[3])
  // "3,40094E+12": digits were lost, the number cannot be rebuilt.
  return decimals.length > exponent || exponent - decimals.length > 2 ? text : m[1] + decimals.padEnd(exponent, '0')
}

/** Check digit of EAN-8, UPC-A, EAN-13 and GTIN-14. */
export function checkDigit(body: string): number {
  let sum = 0
  for (let i = 0; i < body.length; i++) sum += Number(body[body.length - 1 - i]) * (i % 2 === 0 ? 3 : 1)
  return (10 - (sum % 10)) % 10
}

/** A real product code. EAN-13 starting with 2 are numbers a shop prints itself: useless in a shared catalog. */
export function isGtin(code: string): boolean {
  return /^(\d{8}|\d{12,14})$/.test(code) && !/^2\d{12}$/.test(code) && checkDigit(code.slice(0, -1)) === Number(code.at(-1))
}

export type Quantity = { value: number; negative: boolean }

/** "12", "12,00", "1 250", "١٢", "12 btes". Negative stock (oversold in the old software) → 0. Else null. */
export function parseQuantity(text: string): Quantity | null {
  const s = latinDigits(plainNumber(text))
    .toLowerCase()
    .replace(/\s*(b|bt|bts|bte|btes|bo[iî]tes?|unit[eé]?s?|u|pcs?|pi[eè]ces?|box(es)?|علبة|علب|علبه)\.?$/, '')
    .replace(/(\d)\s(?=\d{3}(\D|$))/g, '$1')
    .trim()
  const m = s.match(/^([-−+]?)\s*(\d{1,7})(?:[.,]0+)?$/)
  if (!m) return null
  const n = Number(m[2])
  const negative = (m[1] === '-' || m[1] === '−') && n > 0
  return { value: negative ? 0 : n, negative }
}

/**
 * Sale price cell: "150", "150,50", "1 250.00", "150 MRU", "150 UM", "١٥٠ أوقية" → 150 / 150.5 / 1250…
 * Not a price (empty, text, 0, more than 1 000 000, more than 2 decimals) → null: asked before the import.
 */
export function parsePriceCell(text: string): number | null {
  const s = latinDigits(plainNumber(text))
    .toLowerCase()
    .replace(/\s*(mru|mro|um|ouguiyas?|oug|أوقية|اوقية|أ\.م|ا\.م)\.?$/, '')
    .replace(/[\s\u00a0\u202f]/g, '')
    .replace('٫', '.')
  // "1.250,50" / "1,250.50": the last separator is the decimal one.
  const m = s.match(/^(\d{1,3}(?:[.,]\d{3})*|\d+)(?:[.,](\d{1,2}))?$/)
  if (!m) return null
  const whole = Number(m[1].replace(/[.,]/g, ''))
  const n = whole + (m[2] ? Number(`0.${m[2]}`) : 0)
  return n > 0 && n <= 1_000_000 ? Math.round(n * 100) / 100 : null
}
