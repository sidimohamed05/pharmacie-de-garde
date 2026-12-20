import { client, failServer } from './client'

/*
 * Supervisors (026): medicines added by the pharmacies, shown to citizens at once and reviewed after.
 * The server checks the supervisor on every call (not_admin).
 */

export type PharmacyMedicine = {
  id: string
  name: string
  dci: string | null
  form: string | null
  created_at: string
  hidden: boolean
  hidden_at: string | null
  /** Pharmacy that added it; null if that pharmacy was deleted. */
  pharmacy_id: string | null
  pharmacy_name: string | null
  /** Pharmacies that have it in their stock list. */
  pharmacies: number
}
export type PharmacyMedicineFilter = 'all' | 'visible' | 'hidden'

export const PHARMACY_MEDICINES_PAGE = 50

/** Newest first. `query`: name, ingredient or form (2 characters at least, otherwise everything). */
export async function getPharmacyMedicines(
  query: string,
  filter: PharmacyMedicineFilter,
  offset = 0,
): Promise<{ total: number; items: PharmacyMedicine[] }> {
  const { data, error } = await client().rpc('admin_pharmacy_medicines', {
    p_query: query,
    p_status: filter,
    p_limit: PHARMACY_MEDICINES_PAGE,
    p_offset: offset,
  })
  if (error) failServer('getPharmacyMedicines', error)
  return (data as { total: number; items: PharmacyMedicine[] } | null) ?? { total: 0, items: [] }
}

export type MergeCandidate = {
  id: string
  name: string
  dci: string | null
  form: string | null
  holder: string | null
  official_price: number | null
  /** 0..1 when proposed by similarity; null when found by a search. */
  score: number | null
}

/** Registry medicines to merge into: closest first, or matching `query` (2 characters at least). */
export async function getMergeCandidates(medicineId: string, query = ''): Promise<MergeCandidate[]> {
  const { data, error } = await client().rpc('admin_merge_candidates', { p_medicine_id: medicineId, p_query: query })
  if (error) failServer('getMergeCandidates', error)
  return (data as MergeCandidate[] | null) ?? []
}

/** Hidden: gone for citizens and the other pharmacies, still in the stock of those that have it. */
export async function setMedicineHidden(medicineId: string, hidden: boolean): Promise<void> {
  const { error } = await client().rpc('set_medicine_hidden', { p_medicine_id: medicineId, p_hidden: hidden })
  if (error) failServer('setMedicineHidden', error)
}

/** Moves stock, barcodes and reservations to the registry medicine, then deletes the pharmacy medicine. */
export async function mergeMedicine(medicineId: string, intoId: string): Promise<{ pharmacies: number; barcodes: number; reservations: number }> {
  const { data, error } = await client().rpc('merge_medicine', { p_medicine_id: medicineId, p_into_id: intoId })
  if (error) failServer('mergeMedicine', error)
  return data as { pharmacies: number; barcodes: number; reservations: number }
}
