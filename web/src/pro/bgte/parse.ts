/*
 * BGTE export (« Suivi du stock » → Exporter la liste) → rows.
 * Everything is tolerant: header found by NAMES (not by line number), several spellings per column, values that are
 * texts with spaces / non-breaking spaces / « .000 », codes with trailing spaces, scientific codes, a footer line.
 */
import { checkDigit, isGtin, latinDigits, normalize } from '../import/text'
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
} from './types'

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
  if (/^\d(\.\d+)?E\+?\d+$/i.test(code)) return 'scientific'
  if (/^\d{7}$/.test(code)) return 'cip7'
  if (/^\d+$/.test(code) && isGtin(code)) return 'gtin'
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

function normName(text: string): string {
  return normalize(text)
}

export function toBgteRows(table: Table, headerRow: number, columns: BgteColumns): ParsedFile {
  const get = (row: string[], role: BgteRole): string => (columns[role] === undefined ? '' : cleanCell(row[columns[role]!]))
  const out: BgteRow[] = []
  let ignored = 0
  for (let i = headerRow + 1; i < table.rows.length; i++) {
    const row = table.rows[i]
    const cells = row.map(cleanCell)
    if (cells.every((c) => c === '')) continue
    if (cells.some((c) => FOOTER.test(c)) || TOTAL.test(normalize(get(row, 'name'))) || TOTAL.test(normalize(get(row, 'code')))) {
      ignored++
      continue
    }
    const name = get(row, 'name')
    if (!name || SYNONYM_INDEX.get(normalize(name)) === 'name') {
      ignored++
      continue
    }
    const code = cleanCode(get(row, 'code'))
    const kind = codeKind(code)
    const flags: RowFlag[] = []

    let stock: number | null = null
    const stockCell = get(row, 'stock')
    const stockNumber = parseNumber(stockCell)
    if (stockNumber === null) {
      flags.push('noStock')
    } else {
      stock = Math.round(stockNumber)
      if (stockNumber < 0) {
        flags.push('negative')
        stock = 0
      } else if (!Number.isInteger(stockNumber)) {
        flags.push('fraction')
      }
      if (stock > 100000) {
        flags.push('tooBig')
        stock = null
      }
    }
    const pumpNumber = parseNumber(get(row, 'pump'))
    const priceNumber = parseNumber(get(row, 'price'))
    if (priceNumber !== null && (priceNumber < 0 || priceNumber > 1_000_000)) flags.push('badPrice')
    const pump = pumpNumber !== null && pumpNumber > 0 && pumpNumber <= 10_000_000 ? Math.round(pumpNumber * 100) / 100 : null
    const price = priceNumber !== null && priceNumber > 0 && priceNumber <= 1_000_000 ? Math.round(priceNumber * 100) / 100 : null

    out.push({
      line: i + 1,
      key: kind === 'none' || kind === 'scientific' ? `n:${normName(name)}` : code,
      code,
      codeKind: kind,
      barcode: kind === 'gtin' ? code : '',
      cip13: kind === 'cip7' ? cip7ToCip13(code) : [],
      name,
      family: get(row, 'family'),
      stock,
      pump,
      price,
      flags,
    })
  }

  // The same key twice: same name → one item (stocks added); different names → two items.
  const byKey = new Map<string, BgteRow[]>()
  for (const r of out) byKey.set(r.key, [...(byKey.get(r.key) ?? []), r])
  let duplicates = 0
  const rows: BgteRow[] = []
  for (const r of out) {
    const same = byKey.get(r.key)!
    if (same.length === 1) {
      rows.push(r)
      continue
    }
    const names = new Set(same.map((x) => normName(x.name)))
    if (names.size > 1) r.key = `${r.key}#${normName(r.name)}`
    const first = rows.find((x) => x.key === r.key)
    if (!first) {
      rows.push(r)
    } else {
      duplicates++
      first.stock = first.stock === null || r.stock === null ? (first.stock ?? r.stock) : first.stock + r.stock
      first.pump ??= r.pump
      first.price ??= r.price
      if (!first.flags.includes('duplicate')) first.flags.push('duplicate')
    }
  }

  let announced: number | null = null
  for (let i = 0; i < Math.max(headerRow, 0); i++) {
    const cells = table.rows[i].map(cleanCell)
    const at = cells.findIndex((c) => /nombre d.?articles/i.test(c))
    if (at >= 0) {
      const n = cells
        .slice(at + 1)
        .map(parseNumber)
        .find((v) => v !== null)
      if (n != null) announced = n
    }
  }
  return { headerRow, columns, rows, ignored, duplicates, announced }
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
