/** What a column of the BGTE « Suivi du stock » export holds. */
export type BgteRole = 'code' | 'ref' | 'name' | 'family' | 'pump' | 'stock' | 'price' | 'totIn' | 'totOut' | 'min' | 'stockPer' | 'margin'

export const BGTE_ROLES: BgteRole[] = [
  'code',
  'ref',
  'name',
  'family',
  'pump',
  'stock',
  'price',
  'totIn',
  'totOut',
  'min',
  'stockPer',
  'margin',
]
/** Without these two the file cannot be read: the user maps the columns by hand. */
export const REQUIRED_ROLES: BgteRole[] = ['name', 'stock']

/** Role → column index. */
export type BgteColumns = Partial<Record<BgteRole, number>>

export type CodeKind =
  | 'gtin' // EAN-8 / EAN-13 / CIP13 / GTIN-14 with a valid check digit
  | 'cip7' // French CIP7 (7 digits)
  | 'scientific' // « 6.29E+12 »: Excel destroyed it, not a barcode
  | 'internal' // the software's own code
  | 'none'

export type RowFlag = 'negative' | 'fraction' | 'tooBig' | 'noStock' | 'duplicate' | 'badPrice'

export type BgteRow = {
  /** Line of the file (1-based, as Excel shows it); for a merged duplicate, the first one. */
  line: number
  /** What the pharmacy's links are keyed by (stable across exports). */
  key: string
  code: string
  codeKind: CodeKind
  /** A real barcode (GTIN), or ''. */
  barcode: string
  /** The CIP13 candidates of a CIP7 (the two prefixes of French codes). */
  cip13: string[]
  name: string
  family: string
  /** Units in stock, integer ≥ 0; null when unreadable. */
  stock: number | null
  /** Purchase price (Pump); null when absent or 0. */
  pump: number | null
  /** Sale price (Pu.Vente); null when absent or 0. */
  price: number | null
  flags: RowFlag[]
}

export type ParsedFile = {
  headerRow: number
  columns: BgteColumns
  rows: BgteRow[]
  /** Lines left out: empty, footer (GTI-Palm), repeated titles, totals. */
  ignored: number
  /** Same key twice in the file, merged. */
  duplicates: number
  /** Number of items the title block announces (« Nombre d'articles »), when readable. */
  announced: number | null
}
