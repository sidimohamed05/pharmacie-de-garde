import { client, fail, isInvalidId } from './client'
import type { FoundMedicine, Medicine, MedicineDetails } from './types'

const MEDICINE_COLUMNS = 'id, name, dci, form, holder'

/**
 * General search, on the server (020, 021): any case, accents, several words, typing errors.
 * Reviewed medicines only: an unverified one (018) is found on the page of the pharmacy that has it.
 */
export async function searchMedicines(query: string, limit = 8): Promise<FoundMedicine[]> {
  const { data, error } = await client().rpc('search_medicines', { p_query: query, p_limit: limit })
  if (error) fail('searchMedicines', error)
  return (data as FoundMedicine[] | null) ?? []
}

/** The catalog medicine with this (normalized) barcode, or null. */
export async function findMedicineByBarcode(barcode: string): Promise<Medicine | null> {
  const { data, error } = await client().from('medicines').select(MEDICINE_COLUMNS).eq('barcode', barcode).maybeSingle()
  if (error) fail('findMedicineByBarcode', error)
  return (data as Medicine | null) ?? null
}

type MedicineDetailsRow = Omit<MedicineDetails, 'price_date'> & { release: { released_on: string } | null }

/** One catalog medicine, or null if it does not exist. */
export async function getMedicine(medicineId: string): Promise<MedicineDetails | null> {
  const { data, error } = await client()
    .from('medicines')
    .select(`${MEDICINE_COLUMNS}, official_price, registry_status, release:registry_releases(released_on)`)
    .eq('id', medicineId)
    .maybeSingle()
  if (isInvalidId(error)) return null
  if (error) fail('getMedicine', error)
  if (!data) return null
  const { release, ...medicine } = data as unknown as MedicineDetailsRow
  return { ...medicine, price_date: release?.released_on ?? null }
}
