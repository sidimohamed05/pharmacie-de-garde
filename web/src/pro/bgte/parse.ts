/*
 * Stock file → rows: the ONE reader of the importer (BGTE « Suivi du stock » export, any Excel or CSV).
 * Everything is tolerant: header found by NAMES (not by line number), several spellings per column, values that are
 * texts with spaces / non-breaking spaces / « .000 », codes with trailing spaces, scientific codes, a footer line.
 * Cleaning rules (applied without asking, counted for the preview):
 *   - damaged lines out: empty name, « 0 » or fewer than 2 characters; the « GTI-Palm » footer;
 *   - THEN name and code swapped back: a name without a letter (digits, a barcode) next to a code with words (051);
 *   - a name still without a letter: the item is kept, « صنف بلا اسم — code » (the barcode may still name it);
 *   - lines with the SAME cleaned name (upper case, single spaces — never a similarity) are one item: stocks added,
 *     prices of the line with the most stock (else the first non-zero one), every barcode kept;
 *   - negative stock → 0; a code in scientific notation (E+) is not a barcode; 7 digits = CIP7,
 *     8 or 12–14 digits = barcode, anything else = the software's own code.
 */
import { parseExpiry } from '../../lib/expiry.ts'
import { checkDigit, latinDigits, normalize } from '../import/text.ts'
import type { Table } from '../import/types'
import {
  BGTE_ROLES,
  REQUIRED_ROLES,
  type BgteColumns,
  type BgteRole,
  type BgteRow,
  type CodeKind,
  type ParsedFile,
  type RowFlag,
} from './types.ts'

/** Header spellings per column (compared after normalize(): no case, accents, dots or punctuation). Extend here. */
export const HEADER_SYNONYMS: Record<BgteRole, string[]> = {
  code: [
    'code',
    'code article',
    'code produit',
    'code barre',
    'code barres',
    'codebarre',
    'codebarres',
    'cip',
    'cip13',
    'cip 13',
    'cip7',
    'cip 7',
    'ean',
    'ean13',
    'gtin',
    'كود',
    'الكود',
    'رمز',
    'الرمز',
    'باركود',
  ],
  ref: ['ref', 'reference', 'ref fournisseur', 'ref article'],
  name: [
    'designation',
    'libelle',
    'nom',
    'nom produit',
    'produit',
    'article',
    'medicament',
    'description',
    'intitule',
    'denomination',
    'الاسم',
    'التسمية',
    'اسم الدواء',
    'البيان',
  ],
  form: ['forme', 'forme galenique', 'form', 'الشكل', 'الشكل الصيدلاني'],
  dosage: ['dosage', 'dose', 'الجرعة', 'العيار'],
  expiry: [
    'date pere',
    'date peremption',
    'date de peremption',
    'peremption',
    'perime le',
    'date expiration',
    'date d expiration',
    'expiration',
    'exp',
    'expiry',
    'expiry date',
    'dlc',
    'dluo',
    'تاريخ الانتهاء',
    'تاريخ انتهاء الصلاحية',
    'انتهاء الصلاحية',
    'الصلاحية',
  ],
  family: ['famille', 'categorie', 'classe', 'rayon', 'groupe', 'الفئة', 'العائلة'],
  pump: [
    'pump',
    'pmp',
    'prix moyen pondere',
    'prix achat',
    'prix d achat',
    'pa',
    'pa ht',
    'cout',
    'cout moyen',
    'prix de revient',
    'سعر الشراء',
  ],
  stock: ['stock', 'stock actuel', 'stock reel', 'qte', 'qte stock', 'quantite', 'qty', 'solde', 'dispo', 'المخزون', 'الكمية', 'الرصيد'],
  price: [
    'pu vente',
    'pu.vente',
    'puvente',
    'prix vente',
    'prix de vente',
    'pv',
    'ppv',
    'pvp',
    'pv ttc',
    'prix public',
    'prix ttc',
    'tarif',
    'pu',
    'سعر البيع',
  ],
  totIn: ['tot entree', 'total entree', 'tot entrees', 'entrees', 'entree'],
  totOut: ['tot sortie', 'total sortie', 'tot sorties', 'sorties', 'sortie'],
  min: ['seuil', 'seuil alerte', 'stock mini', 'stock min', 'min', 'mini'],
  stockPer: ['stock per', 'stock periodique', 'stock perime', 'stock peremption'],
  margin: ['marge', 'marge %', 'taux marge'],
}

const SYNONYM_INDEX = new Map<string, BgteRole>()
for (const role of BGTE_ROLES) for (const s of HEADER_SYNONYMS[role]) SYNONYM_INDEX.set(normalize(s), role)

/** Which column a title cell is, or null. Exact spelling first, then « starts with » (« Stock (unités) », « Pu.Vente TTC »). */
export function roleOfHeader(text: string): BgteRole | null {
  const h = normalize(text)
  if (!h || h.length > 40) return null
  const exact = SYNONYM_INDEX.get(h)
  if (exact) return exact
  let best: { role: BgteRole; len: number } | null = null
  for (const [syn, role] of SYNONYM_INDEX) {
    if (syn.length >= 3 && (h.startsWith(syn + ' ') || h.endsWith(' ' + syn)) && (!best || syn.length > best.len))
      best = { role, len: syn.length }
  }
  return best?.role ?? null
}

/** Finds the title line and the columns. `columns` is empty when the shape is not known. */
export function detectHeader(rows: string[][]): {
  headerRow: number
  columns: BgteColumns
} {
  let best = { headerRow: -1, columns: {} as BgteColumns, score: 0 }
  for (let i = 0; i < Math.min(rows.length, 80); i++) {
    const columns: BgteColumns = {}
    rows[i].forEach((cell, c) => {
      const role = roleOfHeader(cell ?? '')
      if (role && columns[role] === undefined) columns[role] = c
    })
    const found = Object.keys(columns).length
    const hasRequired = REQUIRED_ROLES.every((r) => columns[r] !== undefined)
    const score = (hasRequired ? 100 : 0) + found
    if (score > best.score && found >= 2) best = { headerRow: i, columns, score }
  }
  return { headerRow: best.headerRow, columns: best.columns }
}

// ------------------------------------------------------------------ cells
const INVISIBLE = /[\u200b-\u200f\u202a-\u202e\u2066-\u2069\ufeff\u00ad]/g

export const cleanCell = (text: unknown): string =>
  String(text ?? '')
    .replace(INVISIBLE, '')
    .replace(/[\u00a0\u202f\u2009]/g, ' ')
    .replace(/\s+/g, ' ')
    .trim()

/** « 1 250,50 », « 154.3 », « .000 », « 12.000 », « ١٢ » → number, or null when it is not a number. */
export function parseNumber(text: string): number | null {
  let s = latinDigits(cleanCell(text)).replace(/\s/g, '')
  if (!s) return null
  s = s.replace(/^[+]/, '')
  if (/^-?\d+(\.\d+)?e[+-]?\d+$/i.test(s)) {
    const n = Number(s)
    return Number.isFinite(n) ? n : null
  }
  if (s.includes(',') && s.includes('.')) {
    // the last separator is the decimal one
    s = s.lastIndexOf(',') > s.lastIndexOf('.') ? s.replace(/\./g, '').replace(',', '.') : s.replace(/,/g, '')
  } else if (s.includes(',')) {
    s = /^-?\d{1,3}(,\d{3}){2,}$/.test(s) ? s.replace(/,/g, '') : s.replace(',', '.')
  }
  if (!/^-?(\d+\.?\d*|\.\d+)$/.test(s)) return null
  const n = Number(s)
  return Number.isFinite(n) ? n : null
}

/** A code as BGTE prints it: no spaces inside or around. */
export const cleanCode = (text: unknown): string => cleanCell(text).replace(/\s+/g, '').toUpperCase()

export function codeKind(code: string): CodeKind {
  if (!code) return 'none'
  if (/E\+/i.test(code)) return 'scientific'
  if (/^\d{7}$/.test(code)) return 'cip7'
  if (/^(\d{8}|\d{12,14})$/.test(code)) return 'gtin'
  return 'internal'
}

/** CIP7 → the CIP13 printed on the box: 34009 (reimbursed) or 34008 (not) + CIP7 + check digit. */
export function cip7ToCip13(cip7: string): string[] {
  return ['34009', '34008'].map((prefix) => {
    const body = prefix + cip7
    return body + checkDigit(body)
  })
}

const FOOTER = /gti[ -]?palm/i
const TOTAL = /^(sous ?)?(totaux|total|totals|subtotal)( |$)/

/** The cleaned name: upper case, single spaces. Equal names are the same item (same rule as private.import_key, 049). */
export const nameKey = (name: string): string => `n:${cleanCell(name).toUpperCase()}`.slice(0, 200)

/** How an item without a name is called. The server knows this beginning too (private.is_unnamed_label, 051). */
export const UNNAMED_PREFIX = 'صنف بلا اسم — '

/** Digits, punctuation or a destroyed barcode (« 6.29E+12 »): not a name. */
export const isNameless = (name: string): boolean => !/\p{L}/u.test(name) || /^\d+([.,]\d+)?e\+?\d+$/i.test(name)

/** A code column holding the name: two letters at least (« 853-f » is still a code). */
const isWords = (text: string): boolean => !isNameless(text) && (text.match(/\p{L}/gu)?.length ?? 0) >= 2

type Line = {
  line: number
  name: string
  /** What the items are keyed and merged by: the name; for a nameless line, its digits. */
  key: string
  /** The key an import before 051 used, when the line was swapped. */
  oldKey: string | null
  needsName: boolean
  extraCode: string
  code: string
  kind: CodeKind
  family: string
  stock: number | null
  negative: boolean
  pump: number | null
  price: number | null
  expiry: string | null
  badDate: boolean
}

const money = (n: number | null, max: number) => (n !== null && n > 0 && n <= max ? Math.round(n * 100) / 100 : null)

export function toBgteRows(table: Table, headerRow: number, columns: BgteColumns): ParsedFile {
  const get = (row: string[], role: BgteRole): string => (columns[role] === undefined ? '' : cleanCell(row[columns[role]!]))
  const groups = new Map<string, Line[]>()
  let ignored = 0
  let damaged = 0
  let negative = 0
  let brokenCodes = 0
  let badDates = 0
  let swapped = 0
  for (let i = headerRow + 1; i < table.rows.length; i++) {
    const row = table.rows[i]
    const cells = row.map(cleanCell)
    if (cells.every((c) => c === '')) continue
    if (cells.some((c) => FOOTER.test(c)) || TOTAL.test(normalize(get(row, 'name'))) || TOTAL.test(normalize(get(row, 'code')))) {
      ignored++
      continue
    }
    let name = get(row, 'name')
    if (SYNONYM_INDEX.get(normalize(name)) === 'name') {
      ignored++ // a title line repeated on every page
      continue
    }
    if (name === '0' || [...name].length < 2) {
      damaged++
      continue
    }
    // Name and code typed in each other's column (before merging by name).
    const typedCode = get(row, 'code')
    let code = cleanCode(typedCode)
    let oldKey: string | null = null
    if (isNameless(name) && isWords(typedCode)) {
      oldKey = nameKey(name)
      code = cleanCode(name)
      name = typedCode
      swapped++
    }
    const needsName = isNameless(name)

    // A file with the dose or the form in their own columns: two doses are two items.
    for (const extra of [get(row, 'dosage'), get(row, 'form')])
      if (extra && !normalize(name).includes(normalize(extra))) name = `${name} ${extra}`

    const kind = codeKind(code)
    if (kind === 'scientific') brokenCodes++

    const stockNumber = parseNumber(get(row, 'stock'))
    let stock = stockNumber === null ? null : Math.round(stockNumber)
    const isNegative = stockNumber !== null && stockNumber < 0
    if (isNegative) {
      negative++
      stock = 0
    }
    if (stock !== null && stock > 100000) stock = null

    const dateText = get(row, 'expiry')
    const expiry = dateText ? parseExpiry(dateText) : null
    const badDate = dateText !== '' && expiry === null
    if (badDate) badDates++

    const key = nameKey(name)
    // A nameless line may be a barcode typed as the name: it finds the item too.
    const digits = needsName ? cleanCode(name) : ''
    const line: Line = {
      line: i + 1,
      name: needsName ? `${UNNAMED_PREFIX}${code || digits}` : name,
      key,
      oldKey,
      needsName,
      extraCode: digits !== code && (codeKind(digits) === 'gtin' || codeKind(digits) === 'cip7') ? digits : '',
      code,
      kind,
      family: get(row, 'family'),
      stock,
      negative: isNegative,
      pump: money(parseNumber(get(row, 'pump')), 10_000_000),
      price: money(parseNumber(get(row, 'price')), 1_000_000),
      expiry,
      badDate,
    }
    const same = groups.get(key)
    if (same) same.push(line)
    else groups.set(key, [line])
  }

  let merged = 0
  const rows: BgteRow[] = []
  for (const [key, lines] of groups) {
    if (lines.length > 1) merged++
    const first = lines[0]
    // Prices: of the line with the most stock, else the first that has one.
    const biggest = lines.reduce((a, b) => ((b.stock ?? 0) > (a.stock ?? 0) ? b : a), first)
    const pick = (value: (l: Line) => number | null) =>
      ((biggest.stock ?? 0) > 0 ? value(biggest) : null) ?? lines.map(value).find((v) => v !== null) ?? null
    const stocks = lines.map((l) => l.stock).filter((s) => s !== null)
    const stock = stocks.length > 0 ? Math.min(100000, stocks.reduce((a, b) => a + b, 0)) : null

    const barcodes = new Set<string>()
    const cip13 = new Set<string>()
    for (const l of lines) {
      for (const code of [l.code, l.extraCode]) {
        const kind = codeKind(code)
        if (kind === 'gtin') barcodes.add(code)
        if (kind === 'cip7') {
          barcodes.add(code)
          for (const c of cip7ToCip13(code)) cip13.add(c)
        }
      }
    }
    const dates = new Map<string, number>()
    let room = stock ?? 0
    for (const l of lines) {
      const quantity = Math.min(l.stock ?? 0, room)
      if (l.expiry && quantity > 0) {
        dates.set(l.expiry, (dates.get(l.expiry) ?? 0) + quantity)
        room -= quantity
      }
    }

    const flags: RowFlag[] = []
    if (stock === null) flags.push('noStock')
    if (lines.length > 1) flags.push('duplicate')
    if (lines.some((l) => l.negative)) flags.push('negative')
    rows.push({
      line: first.line,
      key,
      code: first.code,
      codeKind: first.kind,
      barcode: [...barcodes][0] ?? '',
      barcodes: [...barcodes, ...cip13],
      cip13: [...cip13],
      name: first.name,
      family: first.family,
      stock,
      pump: pick((l) => l.pump),
      price: pick((l) => l.price),
      batches: [...dates].sort().map(([expires_on, quantity]) => ({ expires_on, quantity })),
      hasDate: lines.some((l) => l.expiry !== null),
      needsName: first.needsName,
      // A key that is still the key of another item (a nameless line with the same digits) stays with that item.
      oldKeys: [...new Set(lines.map((l) => l.oldKey).filter((k): k is string => k !== null && k !== key && !groups.has(k)))],
      flags,
    })
  }

  let announced: number | null = null
  for (let i = 0; i < Math.max(headerRow, 0); i++) {
    const cells = table.rows[i].map(cleanCell)
    const at = cells.findIndex((c) => /nombre d.?articles/i.test(c))
    if (at >= 0) {
      const value = cells[at].split(':')[1]
      const n = [value ?? '', ...cells.slice(at + 1)].map(parseNumber).find((v) => v !== null)
      if (n != null) announced = n
    }
  }
  const isBgte = columns.pump !== undefined && columns.price !== undefined && (announced !== null || ignored > 0)
  return { headerRow, columns, rows, ignored, damaged, merged, negative, brokenCodes, badDates, swapped, announced, isBgte }
}

/** One call: header detection + rows. `columns` given = the user's manual mapping (saved for the pharmacy). */
export function parseBgteTable(table: Table, manual?: BgteColumns): ParsedFile | null {
  if (manual && REQUIRED_ROLES.every((r) => manual[r] !== undefined)) {
    const found = detectHeader(table.rows)
    // The manual mapping tells the columns; the title line is the one detected (or the first line).
    return toBgteRows(table, found.headerRow >= 0 ? found.headerRow : 0, manual)
  }
  const { headerRow, columns } = detectHeader(table.rows)
  if (headerRow < 0 || !REQUIRED_ROLES.every((r) => columns[r] !== undefined)) return null
  return toBgteRows(table, headerRow, columns)
}
