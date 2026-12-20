import { channelName, client, fail, isInvalidId } from './client'
import { DEFAULT_SERVICES, getPharmacyServices } from './subscriptions'
import type { Pharmacy, PharmacyStatus, Unsubscribe } from './types'

// Public columns only (join_code is not readable by anyone, see 001).
const PHARMACY_COLUMNS = 'id, name, quartier, address, phone, whatsapp, lat, lng, maps_url, is_demo'
type PharmacyRow = Omit<Pharmacy, 'verified' | 'stock_online'>
const STATUS_COLUMNS = 'pharmacy_id, is_open, on_duty_today, updated_at'

/** Every pharmacy, by name. */
export async function getPharmacies(): Promise<Pharmacy[]> {
  const [{ data, error }, services] = await Promise.all([
    client().from('pharmacies').select(PHARMACY_COLUMNS).order('name'),
    getPharmacyServices(),
  ])
  if (error) fail('getPharmacies', error)
  return (data as PharmacyRow[]).map((p) => ({ ...p, ...(services.get(p.id) ?? DEFAULT_SERVICES) }))
}

/** Live status of every pharmacy (open now, on duty today). */
export async function getPharmacyStatuses(): Promise<PharmacyStatus[]> {
  const { data, error } = await client().from('pharmacy_status').select(STATUS_COLUMNS)
  if (error) fail('getPharmacyStatuses', error)
  return data as PharmacyStatus[]
}

/** Calls `onChange` each time a pharmacy status changes (Realtime). */
export function subscribePharmacyStatuses(onChange: (status: PharmacyStatus) => void): Unsubscribe {
  const supabase = client()
  const channel = supabase
    .channel(channelName('pharmacy-status'))
    .on('postgres_changes', { event: '*', schema: 'public', table: 'pharmacy_status' }, (payload) => {
      const row = payload.new as PharmacyStatus | undefined
      if (row?.pharmacy_id) onChange(row)
    })
    .subscribe()
  return () => void supabase.removeChannel(channel)
}

/** One pharmacy, or null if it does not exist. */
export async function getPharmacy(pharmacyId: string): Promise<Pharmacy | null> {
  const { data, error } = await client().from('pharmacies').select(PHARMACY_COLUMNS).eq('id', pharmacyId).maybeSingle()
  if (isInvalidId(error)) return null
  if (error) fail('getPharmacy', error)
  if (!data) return null
  const services = await getPharmacyServices(pharmacyId)
  return { ...(data as PharmacyRow), ...(services.get(pharmacyId) ?? DEFAULT_SERVICES) }
}

/** Status of one pharmacy (null if none yet). */
export async function getPharmacyStatus(pharmacyId: string): Promise<PharmacyStatus | null> {
  const { data, error } = await client().from('pharmacy_status').select(STATUS_COLUMNS).eq('pharmacy_id', pharmacyId).maybeSingle()
  if (isInvalidId(error)) return null
  if (error) fail('getPharmacyStatus', error)
  return (data as PharmacyStatus | null) ?? null
}

/** Calls `onChange` when this pharmacy's status changes (Realtime). */
export function subscribePharmacyStatus(pharmacyId: string, onChange: () => void): Unsubscribe {
  const supabase = client()
  const channel = supabase
    .channel(channelName(`pharmacy-status-${pharmacyId}`))
    .on(
      'postgres_changes',
      { event: '*', schema: 'public', table: 'pharmacy_status', filter: `pharmacy_id=eq.${pharmacyId}` },
      () => onChange(),
    )
    .subscribe()
  return () => void supabase.removeChannel(channel)
}
