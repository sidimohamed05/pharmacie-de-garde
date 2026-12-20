import { cleanText } from '../text'
import type { Table } from '../types'

export async function readXlsx(file: File): Promise<Table[]> {
  const { default: readXlsxFile } = await import('read-excel-file/browser')
  // Numbers come back as their exact text (a 13-digit barcode stays a 13-digit barcode).
  const sheets = await readXlsxFile<string>(file, { parseNumber: (s) => s })
  return sheets.map(({ sheet, data }) => ({
    title: sheet,
    rows: data.map((row) =>
      row.map((cell) => {
        if (cell === null || cell === undefined) return ''
        return cell instanceof Date ? cell.toISOString().slice(0, 10) : cleanText(String(cell))
      }),
    ),
  }))
}
