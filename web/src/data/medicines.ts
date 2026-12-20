import { client, fail, isInvalidId } from './client'
import type { Medicine } from './types'

const MEDICINE_COLUMNS = 'id, name, dci, form'

/**
 * Shared medicine catalog for the general search (public, small enough to search in the browser).
 * Reviewed medicines only: an unverified one (018) is found on the page of the pharmacy that has it.
 */
export async function getMedicineCatalog(): Promise<Medicine[]> {
  const { data, error } = await client().from('medicines').select(MEDICINE_COLUMNS).eq('verified', true).order('name').limit(5000)
  if (error) fail('getMedicineCatalog', error)
  return data as Medicine[]
}

/** The catalog medicine with this (normalized) barcode, or null. */
export async function findMedicineByBarcode(barcode: string): Promise<Medicine | null> {
  const { data, error } = await client().from('medicines').select(MEDICINE_COLUMNS).eq('barcode', barcode).maybeSingle()
  if (error) fail('findMedicineByBarcode', error)
  return (data as Medicine | null) ?? null
}

/** One catalog medicine, or null if it does not exist. */
export async function getMedicine(medicineId: string): Promise<Medicine | null> {
  const { data, error } = await client().from('medicines').select(MEDICINE_COLUMNS).eq('id', medicineId).maybeSingle()
  if (isInvalidId(error)) return null
  if (error) fail('getMedicine', error)
  return (data as Medicine | null) ?? null
}
