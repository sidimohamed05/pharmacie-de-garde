import { cleanText } from '../text'
import type { Table } from '../types'

const DELIMITERS = [';', ',', '\t', '|']

export async function readCsv(file: File): Promise<Table[]> {
  const { default: Papa } = await import('papaparse')
  const text = decodeText(new Uint8Array(await file.arrayBuffer()))
  // The right separator is the one that cuts most lines into the same number of columns
  // (a title above the table, or decimal commas, would fool a guess on the first lines).
  let best: { score: number; rows: string[][] } | null = null
  for (const delimiter of DELIMITERS) {
    const rows = Papa.parse<string[]>(text, { delimiter }).data.map((r) => r.map(cleanText))
    const widths = new Map<number, number>()
    for (const r of rows) if (r.length > 1) widths.set(r.length, (widths.get(r.length) ?? 0) + 1)
    const score = Math.max(0, ...widths.values())
    if (!best || score > best.score) best = { score, rows }
  }
  return [{ title: '', rows: best?.rows ?? [] }]
}

/** UTF-8, UTF-16 (Excel "Unicode text"), else the Windows encodings: Arabic 1256 or French 1252. */
export function decodeText(bytes: Uint8Array): string {
  if (bytes[0] === 0xff && bytes[1] === 0xfe) return new TextDecoder('utf-16le').decode(bytes)
  if (bytes[0] === 0xfe && bytes[1] === 0xff) return new TextDecoder('utf-16be').decode(bytes)
  try {
    return new TextDecoder('utf-8', { fatal: true }).decode(bytes)
  } catch {
    const arabic = new TextDecoder('windows-1256').decode(bytes)
    // "DÉSIGNATION" read as Arabic gives an Arabic letter stuck to Latin ones.
    const mixed = arabic.match(/[a-z][\u0621-\u064a]|[\u0621-\u064a][a-z]/gi)?.length ?? 0
    const words = arabic.match(/[\u0621-\u064a]{3,}/g)?.length ?? 0
    return mixed > words ? new TextDecoder('windows-1252').decode(bytes) : arabic
  }
}
