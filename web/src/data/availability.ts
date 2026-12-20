import { channelName, client, fail, isInvalidId, subscribeBroadcast } from './client'
import type { OpeningHours, PharmacyMedicineLevel, PharmacyWithMedicine, StockLevel, Unsubscribe } from './types'

// Citizens never read the stock tables (025): only these functions, one medicine at a time.

type AvailabilityRpcRow = Omit<PharmacyWithMedicine, 'id' | 'stock_online'> & { pharmacy_id: string }

/**
 * Pharmacies OPEN NOW that have the medicine, with its level (available / low).
 * Never a quantity, never a pharmacy at 0 (computed by the server, 013).
 */
export async function getMedicineAvailability(medicineId: string): Promise<PharmacyWithMedicine[]> {
  const { data, error } = await client().rpc('get_medicine_availability', { p_medicine_id: medicineId })
  if (isInvalidId(error)) return []
  if (error) fail('getMedicineAvailability', error)
  return ((data as AvailabilityRpcRow[] | null) ?? []).map(({ pharmacy_id, ...rest }) => ({ id: pharmacy_id, stock_online: true, ...rest }))
}

/**
 * Level of one medicine in every pharmacy that has it, open or closed (pharmacy id → level).
 * Never a quantity. For the map; use getMedicineAvailability for open ones only.
 */
export async function getMedicineStockLevels(medicineId: string): Promise<Map<string, StockLevel>> {
  const { data, error } = await client().rpc('get_medicine_stock_levels', { p_medicine_id: medicineId })
  if (isInvalidId(error)) return new Map()
  if (error) fail('getMedicineStockLevels', error)
  return new Map(((data as { pharmacy_id: string; level: StockLevel }[] | null) ?? []).map((r) => [r.pharmacy_id, r.level]))
}

/** Level of ONE medicine in ONE pharmacy (available / low / out), never a list, never a quantity. */
export async function getPharmacyMedicineLevel(pharmacyId: string, medicineId: string): Promise<PharmacyMedicineLevel> {
  const { data, error } = await client().rpc('get_pharmacy_medicine_level', { p_pharmacy_id: pharmacyId, p_medicine_id: medicineId })
  if (isInvalidId(error)) return { level: 'out', stock_online: true }
  if (error) fail('getPharmacyMedicineLevel', error)
  return data as PharmacyMedicineLevel
}

/** Today's opening hours of a pharmacy (from its schedule), earliest first. Empty = not given. */
export async function getPharmacyHours(pharmacyId: string): Promise<OpeningHours[]> {
  const { data, error } = await client().rpc('get_pharmacy_hours', { p_pharmacy_id: pharmacyId })
  if (isInvalidId(error)) return []
  if (error) fail('getPharmacyHours', error)
  return (data as OpeningHours[] | null) ?? []
}

/** Calls `onChange` when the level of this medicine changes in any pharmacy (database broadcast, 025). */
export function subscribeMedicineLevel(medicineId: string, onChange: () => void): Unsubscribe {
  return subscribeBroadcast(`medicine-level:${medicineId}`, 'changed', onChange)
}

/**
 * Calls `onChange` when the answer of getMedicineAvailability(medicineId) may have changed:
 * the medicine's level somewhere, or any pharmacy opening / closing.
 */
export function subscribeMedicineAvailability(medicineId: string, onChange: () => void): Unsubscribe {
  const supabase = client()
  const stopLevel = subscribeMedicineLevel(medicineId, onChange)
  const channel = supabase
    .channel(channelName(`medicine-availability-${medicineId}`))
    .on('postgres_changes', { event: '*', schema: 'public', table: 'pharmacy_status' }, () => onChange())
    .subscribe()
  return () => {
    stopLevel()
    void supabase.removeChannel(channel)
  }
}
