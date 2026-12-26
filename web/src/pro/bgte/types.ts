/** What a column of the BGTE « Suivi du stock » export holds. */
export type BgteRole = 'code' | 'ref' | 'name' | 'form' | 'dosage' | 'family' | 'pump' | 'stock' | 'price' | 'expiry' | 'totIn' | 'totOut' | 'min' | 'stockPer' | 'margin'

export const BGTE_ROLES: BgteRole[] = [
  'code',
  'ref',
  'name',
  'form',
  'dosage',
  'expiry',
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
  | 'gtin' // 8 or 12–14 digits
  | 'cip7' // French CIP7 (7 digits)
  | 'scientific' // « 6.29E+12 »: Excel destroyed it, not a barcode
  | 'internal' // the software's own code
  | 'none'

export type RowFlag = 'negative' | 'noStock' | 'duplicate'

/** One item of the pharmacy (the lines of the same cleaned name, merged). */
export type BgteRow = {
  /** Line of the file (1-based, as Excel shows it); for a merged item, the first one. */
  line: number
  /** The cleaned name: what the pharmacy's links are keyed by (stable across exports). */
  key: string
  code: string
  codeKind: CodeKind
  /** The first real barcode, or ''. */
  barcode: string
  /** Every code that must find this item when scanned. */
  barcodes: string[]
  /** The CIP13 candidates of the CIP7 codes (the two prefixes of French codes). */
  cip13: string[]
  name: string
  family: string
  /** Units in stock, integer ≥ 0; null when unreadable. */
  stock: number | null
  /** Purchase price (Pump); null when absent or 0. */
  pump: number | null
  /** Sale price (Pu.Vente); null when absent or 0. */
  price: number | null
  /** Boxes by expiry date, when the file gives dates. */
  batches: { expires_on: string; quantity: number }[]
  hasDate: boolean
  /** No name anywhere in the file: imported as « صنف بلا اسم — code » until the pharmacist names it (051). */
  needsName: boolean
  /** Keys an earlier import used for this item (the digits of a swapped line), to correct it instead of adding another. */
  oldKeys: string[]
  flags: RowFlag[]
}

export type ParsedFile = {
  headerRow: number
  columns: BgteColumns
  rows: BgteRow[]
  /** Footer (GTI-Palm), repeated titles, totals. */
  ignored: number
  /** Lines with an empty name, « 0 » or one character. */
  damaged: number
  /** Items made of several lines of the same name. */
  merged: number
  /** Lines with a negative stock (set to 0). */
  negative: number
  /** Codes in scientific notation (E+). */
  brokenCodes: number
  badDates: number
  /** Lines whose name and code were typed in each other's column, put back (051). */
  swapped: number
  /** Number of items the title block announces (« Nombre d'articles »), when readable. */
  announced: number | null
  /** The export of the BGTE software: a full stock, so what disappeared may go to 0. */
  isBgte: boolean
}
