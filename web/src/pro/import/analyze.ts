import { checkDigit, isGtin, latinDigits, normalize, parseQuantity, plainNumber } from './text'
import { ROLES, type Columns, type Role, type Table } from './types'

/** Where the meaning of a column comes from (shown to the owner). */
export type Reason = 'header' | 'content' | 'saved' | 'manual'

export type Analysis = {
  /** Index of the title line in table.rows, or -1: the table has none. */
  headerRow: number
  /** First line of data. */
  start: number
  columns: Columns
  reasons: Partial<Record<Role, Reason>>
}

/** \b does not know Arabic letters. Every pattern is tested on normalize()d text. */
const words = (list: string) => new RegExp(`(^| )(${list})( |$)`)

const HEADER: Record<Role, RegExp> = {
  barcode: words('eans?|ean ?\\d+|gtin|cip|cip ?\\d+|codes? ?barr?es?|code ?barr?|bar ?codes?|(ال)?باركود|.*شريطي'),
  dci: words('dci|substances?|principes?( actifs?)?|molecules?|generic|active|inn|composition|الماده الفعاله|الاسم العلمي|التركيب'),
  form: words('formes?|form|presentation|galenique|(ال)?شكل'),
  dosage: words('dosages?|doses?|strength|concentration|(ال)?جرعه|(ال)?تركيز|(ال)?عيار'),
  quantity: words(
    'qtes?|qts?|quantites?|qty|quantity|stocks?|stk|nbre?|nombre|dispo|disponibles?|on hand|solde|reste|boites?|(ال)?كميه|(ال)?عدد|(ال)?رصيد|(ال)?مخزون|(ال)?متوفر',
  ),
  // Sale price only: "Prix d'achat", "PA", "Cost" are purchase prices (cost, 036).
  price: words(
    "prix|prix (de )?vente|prix public|pv|ppv|pvp|pu|prix unitaire|tarif|price|sale price|selling price|unit price|retail price|(ال)?سعر|سعر (ال)?بيع|(ال)?ثمن|ثمن (ال)?بيع",
  ),
  // Purchase price (036): only from a title, never guessed from the numbers.
  cost: words('prix (d )?achat|prix (de )?revient|pa|pa ht|achat|cout|couts|cost|costs|purchase|purchase price|buying price|wholesale price|(ال)?سعر (ال)?شراء|سعر (ال)?تكلفه|(ال)?تكلفه|(ال)?شراء'),
  // Expiry date (034): optional; read per line, the boxes of a line go into a dated batch.
  expiry: words('peremptions?|dates? (de )?peremption|dates? (d )?expiration|expiration|expiry|expiry date|expire|expires|exp|exp date|dlc|dluo|(ال)?صلاحيه|تاريخ (ال)?صلاحيه|تاريخ (ال)?انتهاء|(ال)?انتهاء'),
  name: words(
    'designations?|libelles?|produits?|articles?|medicaments?|noms?|specialites?|descriptions?|denomination|intitule|names?|medicines?|products?|items?|drugs?|brand|marque|(ال)?اسم|(ال)?ادويه|(ال)?دواء|(ال)?منتج|(ال)?صنف|(ال)?بيان|(ال)?تسميه',
  ),
}

/** Columns that look like a stock or a name but are something else. */
const OTHER = words(
  [
    'ppa|pph|pa|achats?|cost|costs|purchase|wholesale|grossiste|montant|valeur|total|tva|remise|marge|amount|value|(ال)?شراء|(ال)?قيمه',
    'min|mini|minimum|max|maxi|maximum|seuil|alerte|securite|threshold|reorder|(ال)?ادني|(ال)?اقصي',
    'vendue?s?|ventes?|commandee?s?|commandes?|sorties?|entrees?|sold|ordered',
    'date|dates|peremption|expiration|expiry|exp|dlc|dluo|(ال)?صلاحيه|(ال)?انتهاء|(ال)?تاريخ',
    'lots?|batch|serie|(ال)?تشغيله|famille|categorie|category|classe|rayon|emplacement|etagere',
    'fournisseurs?|labo|laboratoires?|fabricant|supplier|manufacturer|(ال)?مورد|(ال)?شركه|(ال)?مختبر',
  ].join('|'),
)
const LINE_NUMBER = /^(n|no|num|numero|nr|ordre|ligne|line|index|id|رقم|م|ر ت)$/
/** May be the barcode or the software's own number: the content decides. */
const PLAIN_CODE = /^(codes?|code (produit|article|medicament)|references?|ref|sku|(ال)?رمز|(ال)?كود)$/

function headerRoles(text: string): Set<Role> | 'other' {
  const h = normalize(text)
  if (!h || h.length > 45) return new Set()
  if (LINE_NUMBER.test(h)) return 'other'
  const roles = new Set(ROLES.filter((r) => HEADER[r].test(h)))
  // "Forme et dosage" is one column; "Nom DCI" is the DCI; "Code article" is not a name.
  if (roles.has('form')) roles.delete('dosage')
  if (roles.has('dci') || roles.has('barcode')) roles.delete('name')
  // "Prix d'achat" holds the word « prix » too: it is the purchase price, not the sale price.
  if (roles.has('cost')) roles.delete('price')
  if (PLAIN_CODE.test(h)) return new Set<Role>(['barcode'])
  // "Stock rayon", "Stock disponible" are quantities; "Stock min", "Valeur stock" are not.
  if (OTHER.test(h) && !(roles.has('quantity') && /(^| )rayon( |$)/.test(h)) && !roles.has('barcode') && !roles.has('expiry') && !roles.has('cost')) return 'other'
  return roles
}

/** Identifies a file layout: the header texts. Empty when the line has fewer than 2 texts. */
export function signatureOf(row: string[] | undefined): string {
  const cells = (row ?? []).map(normalize)
  while (cells.at(-1) === '') cells.pop()
  return cells.filter(Boolean).length < 2 ? '' : cells.join('|').slice(0, 600)
}

const HEADER_SEARCH = 40

function findHeader(table: Table): number {
  let best = -1
  let bestScore = 0
  table.rows.slice(0, HEADER_SEARCH).forEach((row, i) => {
    const roles = new Set<Role>()
    let cells = 0 // at least two title cells: "État du stock des produits" alone is not a header
    let others = 0
    for (const cell of row) {
      const found = headerRoles(cell)
      if (found === 'other') others += 1
      else if (found.size > 0) {
        cells += 1
        found.forEach((r) => roles.add(r))
      }
    }
    if (cells + others < 2 || !(roles.has('name') || roles.has('quantity'))) return
    if (row.some((c) => parseQuantity(c) !== null)) return
    const score = roles.size + others * 0.5
    if (score > bestScore) {
      best = i
      bestScore = score
    }
  })
  return best
}

type Content = { filled: number; barcode: number; cip: number; quantity: number; integers: number[]; fraction: number; text: number; distinct: number; length: number }

function describe(cells: string[]): Content {
  const filled = cells.filter(Boolean).slice(0, 400)
  const share = (test: (c: string) => boolean) => (filled.length ? filled.filter(test).length / filled.length : 0)
  const digits = (c: string) => plainNumber(latinDigits(c)).replace(/\s/g, '')
  return {
    filled: filled.length,
    barcode: share((c) => isGtin(digits(c))),
    cip: share((c) => /^\d{7}$/.test(digits(c))),
    quantity: share((c) => parseQuantity(c) !== null && !isGtin(digits(c))),
    integers: filled.map((c) => parseQuantity(c)?.value).filter((n) => n !== undefined),
    fraction: share((c) => /^\d+[.,]\d+$/.test(c) && !/[.,]0+$/.test(c)),
    text: share((c) => (c.match(/\p{L}/gu)?.length ?? 0) >= 3),
    distinct: filled.length ? new Set(filled).size / filled.length : 0,
    length: filled.length ? filled.reduce((n, c) => n + c.length, 0) / filled.length : 0,
  }
}

const NO = -10

function contentScore(role: Role, c: Content): number {
  if (c.filled === 0) return 0
  switch (role) {
    case 'barcode':
      return c.barcode >= 0.5 ? 3 : c.barcode > 0.1 || c.cip >= 0.5 ? 0 : NO
    case 'quantity': {
      if (c.quantity < 0.5 || c.fraction > 0.2) return NO
      const n = c.integers
      // 1, 2, 3, 4…: line numbers. Very large numbers: codes. (A clear title still wins: +4.)
      const steps = n.filter((v, i) => i > 0 && v === n[i - 1] + 1).length
      if (n.length >= 4 && steps >= (n.length - 1) * 0.9) return -2
      const median = [...n].sort((a, b) => a - b)[Math.floor(n.length / 2)] ?? 0
      return median > 5000 ? -2 : c.quantity >= 0.8 ? 1 : 0
    }
    case 'name':
      return c.text < 0.5 ? NO : 1 + c.distinct * 0.6 + Math.min(c.length / 40, 0.5)
    default:
      // Never guessed from the content alone.
      return 0
  }
}

/** Finds the title line and what each column holds. `saved`: layouts already confirmed (signature → columns). */
export function analyzeTable(table: Table, saved: Record<string, Columns>): Analysis {
  if (table.columns) return { headerRow: -1, start: 0, columns: table.columns, reasons: {} }
  const known = table.rows.slice(0, HEADER_SEARCH).findIndex((r) => signatureOf(r) in saved)
  if (known >= 0) {
    const columns = saved[signatureOf(table.rows[known])]
    return { headerRow: known, start: known + 1, columns, reasons: Object.fromEntries(Object.keys(columns).map((r) => [r, 'saved'])) }
  }
  return analyzeWithHeader(table, findHeader(table))
}

/** Same, with the title line chosen by the owner (-1: none). */
export function analyzeWithHeader(table: Table, headerRow: number): Analysis {
  const { rows } = table
  let start = headerRow + 1
  if (headerRow < 0) {
    // Skip the titles above the table: the data starts where a line has a text and a number.
    const first = rows.findIndex((r) => r.some((c) => /\p{L}{3}/u.test(c)) && r.some((c) => parseQuantity(c) !== null))
    start = Math.max(0, first)
  }
  const data = rows.slice(start)
  const width = rows.reduce((n, r) => Math.max(n, r.length), 0)
  const scores: { role: Role; column: number; score: number; reason: Reason }[] = []
  for (let column = 0; column < width; column++) {
    const title = headerRow >= 0 ? (rows[headerRow][column] ?? '') : ''
    const roles = headerRoles(title)
    if (roles === 'other') continue
    const content = describe(data.map((r) => r[column] ?? ''))
    for (const role of ROLES) {
      // A price column is a price: never a quantity, even if its numbers look like one.
      if (roles.has('price') && role !== 'price') continue
      const titled = roles.has(role)
      const inside = contentScore(role, content)
      let score = inside + (titled ? 4 : 0)
      // Two quantity columns: the real stock wins.
      if (titled && role === 'quantity' && /stock|stk|dispo|solde|reste|رصيد|مخزون|متوفر/.test(normalize(title))) score += 0.5
      if (score >= 1 && (titled || inside >= 1)) scores.push({ role, column, score, reason: titled ? 'header' : 'content' })
    }
  }
  scores.sort((a, b) => b.score - a.score || a.column - b.column)
  const columns: Columns = {}
  const reasons: Analysis['reasons'] = {}
  const used = new Set<number>()
  for (const s of scores) {
    if (columns[s.role] !== undefined || used.has(s.column)) continue
    columns[s.role] = s.column
    reasons[s.role] = s.reason
    used.add(s.column)
  }
  return { headerRow, start, columns, reasons }
}

/** The table most likely to be the stock (a workbook often has other sheets). */
export function bestTable(tables: Table[], saved: Record<string, Columns>): number {
  let best = 0
  let bestScore = -1
  tables.forEach((table, i) => {
    const { columns, headerRow } = analyzeTable(table, saved)
    const complete = columns.name !== undefined && columns.quantity !== undefined
    const score = (complete ? 1e6 : 0) + (headerRow >= 0 ? 1e5 : 0) + Math.min(table.rows.length, 9e4)
    if (score > bestScore) {
      best = i
      bestScore = score
    }
  })
  return best
}

/** CIP7 (7 digits, before 2009) → the CIP13 printed on the box: 34009 + CIP7 + check digit. */
export function cip7to13(code: string): string {
  const body = `34009${code}`
  return body + checkDigit(body)
}

export const isCipTitle = (title: string) => /(^| )cip( ?7)?( |$)/.test(normalize(title))
