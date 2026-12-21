import type {
  OpeningHours,
  Pharmacy,
  PharmacyMedicineLevel,
  PharmacyStatus,
  PharmacyWithMedicine,
  StockLevel,
} from '../types'
import { readLocal, updateLocal, writeLocal } from './db'

/*
 * Last answers of the public citizen reads, saved as they arrive (and by the background sync),
 * given back when there is no connection. Levels are words only (available / low / out), with the
 * time they were seen: never a quantity.
 */

type Saved<T> = { savedAt: number; value: T }

// ------------------------------------------------------------------ pharmacies, statuses

export function savePharmacies(list: Pharmacy[]): Promise<void> {
  return writeLocal<Saved<Pharmacy[]>>('pharmacies', { savedAt: Date.now(), value: list })
}

export async function localPharmacies(): Promise<Pharmacy[] | undefined> {
  return (await readLocal<Saved<Pharmacy[]>>('pharmacies'))?.value
}

export async function localPharmacy(pharmacyId: string): Promise<Pharmacy | undefined> {
  return (await localPharmacies())?.find((p) => p.id === pharmacyId)
}

export function saveStatuses(list: PharmacyStatus[]): Promise<void> {
  return writeLocal<Saved<PharmacyStatus[]>>('statuses', { savedAt: Date.now(), value: list })
}

/** Saved statuses. Each keeps its own updated_at: the screen can tell how old "open" is. */
export async function localStatuses(): Promise<PharmacyStatus[] | undefined> {
  return (await readLocal<Saved<PharmacyStatus[]>>('statuses'))?.value
}

/** One status from the saved list; null if the pharmacy is known but has no status. */
export async function localStatus(pharmacyId: string): Promise<PharmacyStatus | null | undefined> {
  const list = await localStatuses()
  if (!list) return undefined
  return list.find((s) => s.pharmacy_id === pharmacyId) ?? null
}

/** When the pharmacies and their statuses were last saved (ms), or null. */
export async function pharmaciesSavedAt(): Promise<number | null> {
  return (await readLocal<Saved<unknown>>('statuses'))?.savedAt ?? null
}

// ------------------------------------------------------------------ opening hours (028)

export type SavedHours = OpeningHours & { pharmacy_id: string }

export function saveAllHours(list: SavedHours[]): Promise<void> {
  return writeLocal<Saved<SavedHours[]>>('hours', { savedAt: Date.now(), value: list })
}

/** Hours of one pharmacy from the saved list (yesterday → tomorrow), slots already over removed. */
export async function localHours(pharmacyId: string): Promise<OpeningHours[] | undefined> {
  const saved = await readLocal<Saved<SavedHours[]>>('hours')
  if (!saved) return undefined
  const now = Date.now()
  return saved.value
    .filter((h) => h.pharmacy_id === pharmacyId && Date.parse(h.ends_at) > now)
    .map(({ starts_at, ends_at, is_garde }) => ({ starts_at, ends_at, is_garde }))
}

// ------------------------------------------------------------------ last known levels

/** At most this many medicines / pharmacy-medicine pairs are kept (the oldest go first). */
const MAX_MEDICINES = 100
const MAX_LEVELS = 500

function keepNewest<T extends { at: number }>(map: Record<string, T>, max: number): Record<string, T> {
  const entries = Object.entries(map)
  if (entries.length <= max) return map
  return Object.fromEntries(entries.sort((a, b) => b[1].at - a[1].at).slice(0, max))
}

type SavedAvailability = { at: number; rows: PharmacyWithMedicine[] }

/** Open pharmacies that had this medicine, as last seen. */
export function saveAvailability(medicineId: string, rows: PharmacyWithMedicine[]): Promise<void> {
  return updateLocal<Record<string, SavedAvailability>>('availability', (map) =>
    keepNewest({ ...map, [medicineId]: { at: Date.now(), rows: rows.map((r) => ({ ...r, cached_at: undefined })) } }, MAX_MEDICINES),
  )
}

/** The last list seen for this medicine, each row marked with the time it was seen. */
export async function localAvailability(medicineId: string): Promise<PharmacyWithMedicine[] | undefined> {
  const saved = (await readLocal<Record<string, SavedAvailability>>('availability'))?.[medicineId]
  if (!saved) return undefined
  const cachedAt = new Date(saved.at).toISOString()
  return saved.rows.map((r) => ({ ...r, cached_at: cachedAt }))
}

type SavedLevel = { at: number; level: StockLevel | 'out' | null; stock_online: boolean }

export function saveLevel(pharmacyId: string, medicineId: string, value: PharmacyMedicineLevel): Promise<void> {
  return updateLocal<Record<string, SavedLevel>>('levels', (map) =>
    keepNewest({ ...map, [`${pharmacyId}:${medicineId}`]: { at: Date.now(), level: value.level, stock_online: value.stock_online } }, MAX_LEVELS),
  )
}

export async function localLevel(pharmacyId: string, medicineId: string): Promise<PharmacyMedicineLevel | undefined> {
  const saved = (await readLocal<Record<string, SavedLevel>>('levels'))?.[`${pharmacyId}:${medicineId}`]
  if (!saved) return undefined
  return { level: saved.level, stock_online: saved.stock_online, cached_at: new Date(saved.at).toISOString() }
}

/** Levels of one medicine in every pharmacy seen (for the map), from both saved lists. */
export async function localStockLevels(medicineId: string): Promise<Map<string, StockLevel> | undefined> {
  const [levels, availability] = await Promise.all([
    readLocal<Record<string, SavedLevel>>('levels'),
    readLocal<Record<string, SavedAvailability>>('availability'),
  ])
  const found: { at: number; pharmacyId: string; level: StockLevel | 'out' | null }[] = []
  for (const [key, v] of Object.entries(levels ?? {})) {
    const [pharmacyId, med] = key.split(':')
    if (med === medicineId) found.push({ at: v.at, pharmacyId, level: v.level })
  }
  const avail = availability?.[medicineId]
  for (const r of avail?.rows ?? []) found.push({ at: avail!.at, pharmacyId: r.id, level: r.level })
  if (found.length === 0) return undefined
  // The most recent sighting of each pharmacy wins.
  const latest = new Map<string, { at: number; level: StockLevel | 'out' | null }>()
  for (const f of found) if ((latest.get(f.pharmacyId)?.at ?? -1) < f.at) latest.set(f.pharmacyId, f)
  const result = new Map<string, StockLevel>()
  for (const [id, v] of latest) if (v.level === 'available' || v.level === 'low') result.set(id, v.level)
  return result
}
