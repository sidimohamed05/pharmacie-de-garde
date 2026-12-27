/*
 * Money typed by hand. « 10.000 », « 10 000 » and « 10,000 » are ten thousand: a separator followed by
 * exactly 3 digits groups thousands. 1 or 2 digits after it are decimals (« 10,50 »). After another separator, more
 * zeros are still decimals (« 2 900,000 » is 2900). Anything else is not an amount.
 */

export const westernDigits = (text: string): string =>
  text.replace(/[٠-٩]/g, (d) => String(d.charCodeAt(0) - 0x0660)).replace(/[۰-۹]/g, (d) => String(d.charCodeAt(0) - 0x06f0))

const normalize = (text: string): string =>
  westernDigits(text)
    .replace(/٫/g, '.')
    .replace(/٬/g, ',')
    .replace(/[\u00a0\u202f\u2009]/g, ' ')

/** The number meant by `text`, or null. 0 is a valid amount: callers check their own limits. */
export function parseAmount(text: string): number | null {
  const s = normalize(text).trim()
  const plain = /^(\d+)(?:[.,](\d{1,2}))?$/.exec(s)
  if (plain) return Number(`${plain[1]}.${plain[2] ?? '0'}`)
  // Grouped: the same separator between every group, and another one before the decimals.
  const grouped = /^([1-9]\d{0,2}(?:([ .,])\d{3})(?:\2\d{3})*)(?:([.,])(\d{1,2})0*)?$/.exec(s)
  if (!grouped || grouped[3] === grouped[2]) return null
  return Number(`${grouped[1].replace(/[ .,]/g, '')}.${grouped[4] ?? '0'}`)
}

/**
 * A supplier's purchase price of one box: up to 4 decimals (« 12,3456 »). Three digits after a single separator still
 * group thousands (« 10,000 »), unless the number cannot be read that way (« 0,125 », « 1234,500 »).
 */
export function parseUnitCost(text: string): number | null {
  const s = normalize(text).trim()
  const plain = /^(\d+)[.,](\d{1,4})$/.exec(s)
  if (plain && (plain[2].length !== 3 || plain[1].startsWith('0') || plain[1].length > 3)) return Number(`${plain[1]}.${plain[2]}`)
  const grouped = /^([1-9]\d{0,2}(?:([ .,])\d{3})(?:\2\d{3})*)([.,])(\d{1,4})$/.exec(s)
  if (grouped && grouped[3] !== grouped[2]) return Number(`${grouped[1].replace(/[ .,]/g, '')}.${grouped[4]}`)
  return parseAmount(text)
}

/** What a money field keeps while typing: digits and separators (nothing is cut, so « 10.000 » stays whole). */
export function amountDraft(text: string): string {
  return normalize(text)
    .replace(/[^\d., ]/g, '')
    .replace(/^[., ]+/, '')
    .replace(/([., ])[., ]+/g, '$1')
    .slice(0, 14)
}
