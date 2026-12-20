import { cleanText } from '../text'
import { ImportFileError, type Table } from '../types'

const W = 'http://schemas.openxmlformats.org/wordprocessingml/2006/main'
const MAX_XML_BYTES = 60 * 1024 * 1024

const children = (parent: Element, name: string) => [...parent.children].filter((c) => c.namespaceURI === W && c.localName === name)

function cellText(cell: Element): string {
  return cleanText(
    children(cell, 'p')
      .map((p) =>
        [...p.getElementsByTagNameNS(W, '*')]
          .map((n) => (n.localName === 't' ? n.textContent : n.localName === 'tab' || n.localName === 'br' ? ' ' : ''))
          .join(''),
      )
      .join(' '),
  )
}

/** Every table of a Word document. Text outside tables is ignored (v2.8b). */
export async function readDocx(file: File): Promise<Table[]> {
  const { unzipSync, strFromU8 } = await import('fflate')
  const files = unzipSync(new Uint8Array(await file.arrayBuffer()), {
    filter: (f) => {
      if (f.name !== 'word/document.xml') return false
      if (f.originalSize > MAX_XML_BYTES) throw new ImportFileError('tooBig')
      return true
    },
  })
  const xml = files['word/document.xml']
  if (!xml) throw new ImportFileError('unreadable')
  const doc = new DOMParser().parseFromString(strFromU8(xml), 'application/xml')
  if (doc.getElementsByTagName('parsererror').length > 0) throw new ImportFileError('unreadable')

  const tables = [...doc.getElementsByTagNameNS(W, 'tbl')].map((tbl, i) => ({
    title: String(i + 1),
    rows: children(tbl, 'tr').map((tr) =>
      children(tr, 'tc').flatMap((tc) => {
        // A cell over several columns keeps its text in the first one.
        const props = children(tc, 'tcPr')[0]
        const span = Number((props && children(props, 'gridSpan')[0])?.getAttributeNS(W, 'val') ?? 1) || 1
        return [cellText(tc), ...Array<string>(Math.min(span, 60) - 1).fill('')]
      }),
    ),
  }))
  return mergeContinued(tables)
}

/** Word often splits a long list into one table per page: same number of columns → one table. */
function mergeContinued(tables: Table[]): Table[] {
  const out: Table[] = []
  const width = (t: Table) => Math.max(0, ...t.rows.map((r) => r.length))
  for (const t of tables) {
    const last = out.at(-1)
    if (last && width(last) === width(t) && width(t) >= 2) last.rows.push(...t.rows)
    else out.push({ ...t, rows: [...t.rows] })
  }
  return out
}
