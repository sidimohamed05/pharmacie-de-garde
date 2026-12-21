import { fold } from '../../lib/search'
import { client, fail } from '../client'
import type { FoundMedicine, MedicineDetails, MedicineSource } from '../types'
import { readLocal, writeLocal } from './db'

/*
 * National registry (and medicines added by pharmacies) kept on the phone for search without a
 * connection (028). Downloaded whole once, then only what changed since the last time.
 */

/** [id, name, dci, form, holder, official price, source], as sent by offline_catalog. */
type CatalogRow = [string, string, string | null, string | null, string | null, number | string | null, MedicineSource]

type SavedCatalog = {
  /** Server time of the last answer: the next request asks for changes since then. */
  since: string
  /** When it was saved on this phone (ms). */
  savedAt: number
  rows: CatalogRow[]
}

type CatalogAnswer = { server_time: string; full: boolean; total: number; rows: CatalogRow[]; removed: string[] }

const KEY = 'catalog'

let memory: { saved: SavedCatalog; index: Indexed[] | null } | null = null

async function loadCatalog(): Promise<SavedCatalog | undefined> {
  if (memory) return memory.saved
  const saved = await readLocal<SavedCatalog>(KEY)
  if (saved && !memory) memory = { saved, index: null }
  return memory?.saved
}

async function fetchCatalog(since: string | null): Promise<CatalogAnswer> {
  const { data, error } = await client().rpc('offline_catalog', { p_since: since })
  if (error) fail('offline_catalog', error)
  return data as CatalogAnswer
}

/**
 * Brings the saved catalog up to date: everything the first time, then the changes only.
 * A count that differs from the server's (a medicine deleted or merged) → everything again.
 */
export async function syncCatalog(): Promise<void> {
  const saved = await loadCatalog()
  let answer = await fetchCatalog(saved?.since ?? null)
  let rows: CatalogRow[]
  if (answer.full || !saved) {
    rows = answer.rows
  } else {
    const byId = new Map(saved.rows.map((r) => [r[0], r]))
    for (const id of answer.removed) byId.delete(id)
    for (const r of answer.rows) byId.set(r[0], r)
    rows = [...byId.values()]
    if (rows.length !== answer.total) {
      answer = await fetchCatalog(null)
      rows = answer.rows
    }
  }
  if (!answer.full && answer.rows.length === 0 && answer.removed.length === 0 && saved) {
    // Nothing changed: only the date moves (no rewrite of the whole list).
    const next = { ...saved, since: answer.server_time, savedAt: Date.now() }
    memory = { saved: next, index: memory?.index ?? null }
    await writeLocal(KEY, next)
    return
  }
  const next: SavedCatalog = { since: answer.server_time, savedAt: Date.now(), rows }
  memory = { saved: next, index: null }
  await writeLocal(KEY, next)
}

/** When the saved catalog was last brought up to date (ms), or null if there is none. */
export async function catalogSavedAt(): Promise<number | null> {
  return (await loadCatalog())?.savedAt ?? null
}

// ------------------------------------------------------------------ search on the phone

type Indexed = { row: CatalogRow; text: string; name: string; namesake: boolean }

function buildIndex(rows: CatalogRow[]): Indexed[] {
  const holders = new Map<string, Set<string>>()
  for (const r of rows) {
    const key = `${fold(r[1])}|${fold(r[3] ?? '')}`
    holders.set(key, (holders.get(key) ?? new Set()).add(fold(r[4] ?? '')))
  }
  return rows.map((row) => ({
    row,
    text: fold(`${row[1]} ${row[2] ?? ''} ${row[3] ?? ''}`).replace(/\s+/g, ' '),
    name: fold(row[1]),
    namesake: (holders.get(`${fold(row[1])}|${fold(row[3] ?? '')}`)?.size ?? 0) > 1,
  }))
}

function toFound(item: Indexed): FoundMedicine {
  const [id, name, dci, form, holder, , source] = item.row
  // Availability is not known without the server: never claimed.
  return { id, name, dci, form, holder, available: false, namesake: item.namesake, source }
}

/**
 * Same idea as search_medicines (020, 026): every word must appear in name + DCI + form, any case
 * or accent; names starting with the text first. undefined = no saved catalog.
 */
export async function searchLocalMedicines(query: string, limit: number): Promise<FoundMedicine[] | undefined> {
  const saved = await loadCatalog()
  if (!saved || !memory) return undefined
  memory.index ??= buildIndex(saved.rows)
  const q = fold(query).replace(/\s+/g, ' ').slice(0, 80)
  if (q.length < 2) return []
  const words = q.split(' ').slice(0, 8)
  const rank = (item: Indexed) => (item.text.startsWith(q) ? 0 : item.name.includes(words[0]) ? 1 : 2)
  return memory.index
    .filter((item) => words.every((w) => item.text.includes(w)))
    .map((item) => ({ item, rank: rank(item) }))
    .sort(
      (a, b) =>
        a.rank - b.rank ||
        Number(a.item.row[6] !== 'registry') - Number(b.item.row[6] !== 'registry') ||
        a.item.row[1].localeCompare(b.item.row[1]) ||
        (a.item.row[3] ?? '').localeCompare(b.item.row[3] ?? ''),
    )
    .slice(0, Math.min(Math.max(limit, 1), 20))
    .map(({ item }) => toFound(item))
}

/** A medicine from the saved catalog (no registry edition, no registry status), or undefined. */
export async function getLocalMedicine(medicineId: string): Promise<MedicineDetails | undefined> {
  const saved = await loadCatalog()
  const row = saved?.rows.find((r) => r[0] === medicineId)
  if (!row) return undefined
  const [id, name, dci, form, holder, price, source] = row
  return {
    id,
    name,
    dci,
    form,
    holder,
    official_price: price === null ? null : Number(price),
    registry_status: null,
    source,
    price_date: null,
  }
}
