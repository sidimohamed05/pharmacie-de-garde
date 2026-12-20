import { channelName, client, fail, isInvalidId } from './client'
import type { PharmacyMedicine, PharmacyWithMedicine, StockLevel, Unsubscribe } from './types'

type AvailabilityRpcRow = Omit<PharmacyWithMedicine, 'id'> & { pharmacy_id: string }

/**
 * Pharmacies OPEN NOW that have the medicine, with its level (available / low).
 * Never a quantity, never a pharmacy at 0 (computed by the server, 013).
 */
export async function getMedicineAvailability(medicineId: string): Promise<PharmacyWithMedicine[]> {
  const { data, error } = await client().rpc('get_medicine_availability', { p_medicine_id: medicineId })
  if (isInvalidId(error)) return []
  if (error) fail('getMedicineAvailability', error)
  return ((data as AvailabilityRpcRow[] | null) ?? []).map(({ pharmacy_id, ...rest }) => ({ id: pharmacy_id, ...rest }))
}

/**
 * Level of one medicine in every pharmacy that has it, open or closed (pharmacy id → level).
 * Public table, never a quantity. For the map; use getMedicineAvailability for open ones only.
 */
export async function getMedicineStockLevels(medicineId: string): Promise<Map<string, StockLevel>> {
  const { data, error } = await client()
    .from('availability')
    .select('pharmacy_id, level')
    .eq('medicine_id', medicineId)
    .in('level', ['available', 'low'])
  if (isInvalidId(error)) return new Map()
  if (error) fail('getMedicineStockLevels', error)
  return new Map(((data as { pharmacy_id: string; level: StockLevel }[] | null) ?? []).map((r) => [r.pharmacy_id, r.level]))
}

/**
 * Calls `onChange` when the answer of getMedicineAvailability(medicineId) may have changed:
 * the medicine's level somewhere, or any pharmacy opening / closing.
 * Realtime cannot filter DELETE events: they are matched here.
 */
export function subscribeMedicineAvailability(medicineId: string, onChange: () => void): Unsubscribe {
  const supabase = client()
  const filter = `medicine_id=eq.${medicineId}`
  const channel = supabase
    .channel(channelName(`medicine-availability-${medicineId}`))
    .on('postgres_changes', { event: 'INSERT', schema: 'public', table: 'availability', filter }, () => onChange())
    .on('postgres_changes', { event: 'UPDATE', schema: 'public', table: 'availability', filter }, () => onChange())
    .on('postgres_changes', { event: 'DELETE', schema: 'public', table: 'availability' }, (payload) => {
      if ((payload.old as { medicine_id?: string }).medicine_id === medicineId) onChange()
    })
    .on('postgres_changes', { event: '*', schema: 'public', table: 'pharmacy_status' }, () => onChange())
    .subscribe()
  return () => void supabase.removeChannel(channel)
}

type PharmacyMedicineRow = { level: StockLevel; medicine: { id: string; name: string; dci: string | null; form: string | null } }

/** Medicines in stock at one pharmacy, with their level, by name. */
export async function getPharmacyMedicines(pharmacyId: string): Promise<PharmacyMedicine[]> {
  const { data, error } = await client()
    .from('availability')
    .select('level, medicine:medicines(id, name, dci, form)')
    .eq('pharmacy_id', pharmacyId)
    .in('level', ['available', 'low'])
  if (isInvalidId(error)) return []
  if (error) fail('getPharmacyMedicines', error)
  return ((data as unknown as PharmacyMedicineRow[] | null) ?? [])
    .map((r) => ({ ...r.medicine, level: r.level }))
    .sort((a, b) => a.name.localeCompare(b.name) || (a.form ?? '').localeCompare(b.form ?? ''))
}

/** Calls `onChange` when the stock levels of this pharmacy change (Realtime). */
export function subscribePharmacyMedicines(pharmacyId: string, onChange: () => void): Unsubscribe {
  const supabase = client()
  const filter = `pharmacy_id=eq.${pharmacyId}`
  const channel = supabase
    .channel(channelName(`pharmacy-medicines-${pharmacyId}`))
    .on('postgres_changes', { event: 'INSERT', schema: 'public', table: 'availability', filter }, () => onChange())
    .on('postgres_changes', { event: 'UPDATE', schema: 'public', table: 'availability', filter }, () => onChange())
    .on('postgres_changes', { event: 'DELETE', schema: 'public', table: 'availability' }, (payload) => {
      if ((payload.old as { pharmacy_id?: string }).pharmacy_id === pharmacyId) onChange()
    })
    .subscribe()
  return () => void supabase.removeChannel(channel)
}
