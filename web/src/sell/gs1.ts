import { normalizeBarcode } from './scan.ts'

/**
 * What a scanned box says. A GS1 DataMatrix (medicine boxes in France and many other countries) carries
 * (01) GTIN, (17) expiry YYMMDD, (10) batch number, (21) serial; an EAN-13 carries only the code.
 */
export type ScanInfo = {
  /** The code as the dictionary stores it ('' when unreadable). */
  code: string
  /** Expiry date YYYY-MM-DD (day 00 = last day of the month), or null. */
  expiry: string | null
  /** Batch / lot number, or null. */
  lot: string | null
  /** True when the text is a GS1 element string (it carried an application identifier). */
  gs1: boolean
}

const GS = String.fromCharCode(29)
/** Application identifiers with a fixed length (digits). */
const FIXED: Record<string, number> = { '00': 18, '01': 14, '02': 14, '11': 6, '12': 6, '13': 6, '15': 6, '16': 6, '17': 6, '20': 2 }
/** Variable length (up to 20 characters, ended by the group separator). */
const VARIABLE = new Set(['10', '21', '22', '30', '37', '90', '91', '92', '93', '94', '95', '96', '97', '98', '99'])

/** YYMMDD → YYYY-MM-DD. Day 00 means « end of month ». Null when the date cannot exist. */
export function gs1Date(yymmdd: string): string | null {
  if (!/^\d{6}$/.test(yymmdd)) return null
  const year = 2000 + Number(yymmdd.slice(0, 2))
  const month = Number(yymmdd.slice(2, 4))
  let day = Number(yymmdd.slice(4, 6))
  if (month < 1 || month > 12) return null
  const last = new Date(Date.UTC(year, month, 0)).getUTCDate()
  if (day === 0) day = last
  if (day > last) return null
  return `${year}-${String(month).padStart(2, '0')}-${String(day).padStart(2, '0')}`
}

/** Element string → { AI: value }, from "(01)…(17)…" or from the raw "01…17…10…<GS>21…" form. Stops at an unknown AI. */
function fields(raw: string): Record<string, string> {
  const out: Record<string, string> = {}
  const text = raw.replace(/^\][A-Za-z]\d/, '')
  if (/^\s*\(\d{2,4}\)/.test(text)) {
    for (const m of text.matchAll(/\((\d{2,4})\)([^(]*)/g)) out[m[1]] = m[2].split(GS).join('').trim()
    return out
  }
  let rest = text.replace(/^\x1d+/, '').replace(/\s/g, '')
  if (!/^01\d{14}/.test(rest)) return out
  while (rest.length >= 2) {
    const ai = rest.slice(0, 2)
    if (FIXED[ai]) {
      const len = FIXED[ai]
      if (rest.length < 2 + len) break
      out[ai] = rest.slice(2, 2 + len)
      rest = rest.slice(2 + len)
    } else if (VARIABLE.has(ai)) {
      const end = rest.indexOf(GS)
      const value = end === -1 ? rest.slice(2) : rest.slice(2, end)
      out[ai] = value.slice(0, 20)
      if (end === -1) break
      rest = rest.slice(end + 1)
    } else {
      break
    }
    rest = rest.replace(/^\x1d+/, '')
  }
  return out
}

export function parseScan(raw: string): ScanInfo {
  const f = fields(raw)
  const gs1 = Boolean(f['01'])
  return {
    code: normalizeBarcode(raw),
    expiry: f['17'] ? gs1Date(f['17']) : null,
    lot: f['10'] ? f['10'].slice(0, 40) : null,
    gs1,
  }
}
