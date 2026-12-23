/*
 * Stock import: file → Table (extract/) → columns (analyze.ts) → FileRow (rows.ts)
 * → catalog matching (server, 018) → review and plan (review.ts) → batches (server).
 * Everything up to the matching happens in the browser: the file itself is never sent.
 */

/** A medicine's information a column can hold. */
export type Role = 'name' | 'form' | 'dosage' | 'dci' | 'barcode' | 'quantity' | 'price' | 'cost' | 'expiry'
/** price: the sale price (027). cost: the purchase price of the boxes (036), only from a titled column. Both optional. */
export const ROLES: Role[] = ['name', 'quantity', 'barcode', 'form', 'dosage', 'dci', 'price', 'cost', 'expiry']

/** Role → column index. Name and quantity are required to go on. */
export type Columns = Partial<Record<Role, number>>

/** Raw texts of one sheet or one Word table. `rows[i]` is line i + 1 of the file. */
export type Table = {
  /** Sheet name; empty when there is nothing to choose from. */
  title: string
  rows: string[][]
  /** Set by a reader that already knows what each column is (an AI reader, v2.8b): no detection. */
  columns?: Columns
}

/**
 * Reads one family of files into tables. To support a new kind of file (v2.8b: free text, PDF,
 * photo through the Claude API), add an Extractor to extract/index.ts: nothing else changes.
 */
export type Extractor = {
  extensions: string[]
  read: (file: File) => Promise<Table[]>
}

export type ImportFileErrorCode = 'unsupported' | 'oldFormat' | 'unreadable' | 'empty' | 'tooMany' | 'tooBig'

export class ImportFileError extends Error {
  readonly code: ImportFileErrorCode
  constructor(code: ImportFileErrorCode) {
    super(code)
    this.code = code
  }
}

export const MAX_IMPORT_ROWS = 5000
export const MAX_FILE_BYTES = 10 * 1024 * 1024
/** Same limit as the server. */
export const MAX_QUANTITY = 100000
