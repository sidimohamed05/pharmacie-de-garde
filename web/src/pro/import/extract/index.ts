import { ImportFileError, MAX_FILE_BYTES, MAX_IMPORT_ROWS, type Extractor, type Table } from '../types'

const EXTRACTORS: Extractor[] = [
  { extensions: ['xlsx'], read: async (file) => (await import('./xlsx')).readXlsx(file) },
  { extensions: ['csv', 'txt', 'tsv'], read: async (file) => (await import('./csv')).readCsv(file) },
  { extensions: ['docx'], read: async (file) => (await import('./docx')).readDocx(file) },
]

export const ACCEPTED_FILES = EXTRACTORS.flatMap((e) => e.extensions.map((x) => `.${x}`)).join(',')

const isEmptyRow = (row: string[]) => row.every((c) => c === '')

/** Reads the file in the browser. Throws ImportFileError. Tables without any content are left out. */
export async function extractTables(file: File, maxRows: number = MAX_IMPORT_ROWS): Promise<Table[]> {
  const extension = file.name.toLowerCase().split('.').pop() ?? ''
  if (extension === 'xls' || extension === 'doc') throw new ImportFileError('oldFormat')
  const extractor = EXTRACTORS.find((e) => e.extensions.includes(extension))
  if (!extractor) throw new ImportFileError('unsupported')
  if (file.size > MAX_FILE_BYTES) throw new ImportFileError('tooBig')
  let tables: Table[]
  try {
    tables = await extractor.read(file)
  } catch (error) {
    if (error instanceof ImportFileError) throw error
    console.error('[import] read', error)
    throw new ImportFileError('unreadable')
  }
  tables = tables.filter((t) => t.rows.some((r) => !isEmptyRow(r)))
  if (tables.length === 0) throw new ImportFileError('empty')
  // Excel files can have thousands of formatted but empty lines.
  if (tables.every((t) => t.rows.filter((r) => !isEmptyRow(r)).length > maxRows + 50)) throw new ImportFileError('tooMany')
  return tables
}
