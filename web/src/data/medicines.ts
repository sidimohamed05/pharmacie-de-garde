import { client, fail, isInvalidId } from './client'
import { getLocalMedicine, searchLocalMedicines } from './offline/catalog'
import { remoteOrLocal } from './offline/network'
import type { FoundMedicine, Medicine, MedicineDetails } from './types'

const MEDICINE_COLUMNS = 'id, name, dci, form, holder'

/**
 * General search, on the server (020, 021): any case, accents, several words, typing errors.
 * Registry medicines and those added by a pharmacy (source, 026); never one hidden by a supervisor.
 */
export function searchMedicines(query: string, limit = 8): Promise<FoundMedicine[]> {
  return remoteOrLocal(
    async () => {
      const { data, error } = await client().rpc('search_medicines', { p_query: query, p_limit: limit })
      if (error) fail('searchMedicines', error)
      return (data as FoundMedicine[] | null) ?? []
    },
    // Without a connection: the national registry saved on the phone (028), no availability.
    () => searchLocalMedicines(query, limit),
  )
}

/**
 * The medicine of this barcode, or null. Citizens see only codes that are confirmed by two pharmacies or official
 * (045: the shared barcode dictionary); a lone suggestion or a disputed code is never shown.
 */
export async function findMedicineByBarcode(barcode: string): Promise<Medicine | null> {
  const { data, error } = await client().rpc('find_medicine_by_barcode', { p_code: barcode })
  if (error) fail('findMedicineByBarcode', error)
  return (data as Medicine | null) ?? null
}

type MedicineDetailsRow = Omit<MedicineDetails, 'price_date'> & { release: { released_on: string } | null }

/** One catalog medicine, or null if it does not exist. Without a connection: from the saved registry. */
export function getMedicine(medicineId: string): Promise<MedicineDetails | null> {
  return remoteOrLocal(() => fetchMedicine(medicineId), () => getLocalMedicine(medicineId))
}

async function fetchMedicine(medicineId: string): Promise<MedicineDetails | null> {
  const { data, error } = await client()
    .from('medicines')
    .select(`${MEDICINE_COLUMNS}, official_price, registry_status, source, release:registry_releases(released_on)`)
    .eq('id', medicineId)
    .maybeSingle()
  if (isInvalidId(error)) return null
  if (error) fail('getMedicine', error)
  if (!data) return null
  const { release, ...medicine } = data as unknown as MedicineDetailsRow
  return { ...medicine, price_date: release?.released_on ?? null }
}
