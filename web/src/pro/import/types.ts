/*
 * Reading a file into tables, in the browser (the file itself is never sent). What the tables mean is pro/bgte/parse.ts.
 */

/** Raw texts of one sheet or one Word table. `rows[i]` is line i + 1 of the file. */
export type Table = {
  /** Sheet name; empty when there is nothing to choose from. */
  title: string
  rows: string[][]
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
