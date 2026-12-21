import { channelName, client, fail, isInvalidId, subscribeBroadcast } from './client'
import { localAvailability, localHours, localLevel, localStockLevels, saveAvailability, saveLevel } from './offline/cache'
import { remoteOrLocal } from './offline/network'
import type { OpeningHours, PharmacyMedicineLevel, PharmacyWithMedicine, StockLevel, Unsubscribe } from './types'

// Citizens never read the stock tables (025): only these functions, one medicine at a time.

type AvailabilityRpcRow = Omit<PharmacyWithMedicine, 'id' | 'stock_online'> & { pharmacy_id: string }

/**
 * Pharmacies OPEN NOW that have the medicine, with its level (available / low).
 * Never a quantity, never a pharmacy at 0 (computed by the server, 013).
 */
export function getMedicineAvailability(medicineId: string): Promise<PharmacyWithMedicine[]> {
  return remoteOrLocal(async () => {
    const { data, error } = await client().rpc('get_medicine_availability', { p_medicine_id: medicineId })
    if (isInvalidId(error)) return []
    if (error) fail('getMedicineAvailability', error)
    const rows = ((data as AvailabilityRpcRow[] | null) ?? []).map(({ pharmacy_id, ...rest }) => ({ id: pharmacy_id, stock_online: true, ...rest }))
    void saveAvailability(medicineId, rows)
    return rows
  }, () => localAvailability(medicineId)) // rows marked with cached_at
}

/**
 * Level of one medicine in every pharmacy that has it, open or closed (pharmacy id → level).
 * Never a quantity. For the map; use getMedicineAvailability for open ones only.
 */
export function getMedicineStockLevels(medicineId: string): Promise<Map<string, StockLevel>> {
  return remoteOrLocal(async () => {
    const { data, error } = await client().rpc('get_medicine_stock_levels', { p_medicine_id: medicineId })
    if (isInvalidId(error)) return new Map()
    if (error) fail('getMedicineStockLevels', error)
    return new Map(((data as { pharmacy_id: string; level: StockLevel }[] | null) ?? []).map((r) => [r.pharmacy_id, r.level]))
  }, () => localStockLevels(medicineId)) // last levels seen on this phone
}

/** Level of ONE medicine in ONE pharmacy (available / low / out), never a list, never a quantity. */
export function getPharmacyMedicineLevel(pharmacyId: string, medicineId: string): Promise<PharmacyMedicineLevel> {
  return remoteOrLocal(async () => {
    const { data, error } = await client().rpc('get_pharmacy_medicine_level', { p_pharmacy_id: pharmacyId, p_medicine_id: medicineId })
    if (isInvalidId(error)) return { level: 'out' as const, stock_online: true }
    if (error) fail('getPharmacyMedicineLevel', error)
    void saveLevel(pharmacyId, medicineId, data as PharmacyMedicineLevel)
    return data as PharmacyMedicineLevel
  }, () => localLevel(pharmacyId, medicineId)) // marked with cached_at
}

/** Today's opening hours of a pharmacy (from its schedule), earliest first. Empty = not given. */
export function getPharmacyHours(pharmacyId: string): Promise<OpeningHours[]> {
  return remoteOrLocal(async () => {
    const { data, error } = await client().rpc('get_pharmacy_hours', { p_pharmacy_id: pharmacyId })
    if (isInvalidId(error)) return []
    if (error) fail('getPharmacyHours', error)
    return (data as OpeningHours[] | null) ?? []
  }, () => localHours(pharmacyId)) // saved by the background sync (028)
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
