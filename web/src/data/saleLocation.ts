import type { SaleLocationRule, SalePosition } from '../lib/saleLocation'
import { client, failServer } from './client'

/*
 * « Sales inside the pharmacy only » (059): the setting, the approved computers, the journal.
 * Server refusals are DataError('rejected') with the server key as message.
 */

export type { SaleLocationRule, SalePosition } from '../lib/saleLocation'

/** Any member who sells. Errors: not_member, viewer_read_only, subscription_inactive. */
export async function getSaleLocationRule(pharmacyId: string, device: string | null): Promise<SaleLocationRule> {
  const { data, error } = await client().rpc('sale_location_rule', { p_pharmacy_id: pharmacyId, p_device: device })
  if (error) failServer('getSaleLocationRule', error)
  return data as SaleLocationRule
}

/** Owner / co-owner. Errors: not_owner, invalid_sale_radius, pharmacy_location_missing. */
export async function setSaleLocationSettings(pharmacyId: string, enabled: boolean, radius: number): Promise<void> {
  const { error } = await client().rpc('set_sale_location_settings', { p_pharmacy_id: pharmacyId, p_enabled: enabled, p_radius_m: radius })
  if (error) failServer('setSaleLocationSettings', error)
}

export type SaleDevice = { id: string; name: string; added_at: string; added_by: string | null; last_used_at: string | null; is_current: boolean }

export async function getSaleDevices(pharmacyId: string, device: string | null): Promise<SaleDevice[]> {
  const { data, error } = await client().rpc('sale_devices', { p_pharmacy_id: pharmacyId, p_device: device })
  if (error) failServer('getSaleDevices', error)
  return (data as SaleDevice[] | null) ?? []
}

/** Errors: not_owner, invalid_device, invalid_device_name, too_many_devices. */
export async function approveSaleDevice(pharmacyId: string, device: string, name: string): Promise<void> {
  const { error } = await client().rpc('approve_sale_device', { p_pharmacy_id: pharmacyId, p_device: device, p_name: name })
  if (error) failServer('approveSaleDevice', error)
}

export async function revokeSaleDevice(pharmacyId: string, id: string): Promise<void> {
  const { error } = await client().rpc('revoke_sale_device', { p_pharmacy_id: pharmacyId, p_device_id: id })
  if (error) failServer('revokeSaleDevice', error)
}

/** A flagged sale or a refused mock position. */
export type SaleLocationStatus = 'outside' | 'inaccurate' | 'no_location' | 'mock'
export type SaleLocationEvent = {
  id: number
  kind: 'sale' | 'mock'
  status: SaleLocationStatus
  sold_at: string
  recorded_at: string
  offline: boolean
  person: string | null
  distance_m: number | null
  accuracy_m: number | null
  lat: number | null
  lng: number | null
  total: number | null
}

/** Owner / co-owner, newest first (50). */
export async function getSaleLocationEvents(pharmacyId: string): Promise<SaleLocationEvent[]> {
  const { data, error } = await client().rpc('sale_location_events', { p_pharmacy_id: pharmacyId })
  if (error) failServer('getSaleLocationEvents', error)
  return (data as SaleLocationEvent[] | null) ?? []
}

export type SaleLocationFlag = { ticket_id: string; status: SaleLocationStatus; distance_m: number | null }

export async function getSaleLocationFlags(pharmacyId: string, ticketIds: string[]): Promise<SaleLocationFlag[]> {
  const { data, error } = await client().rpc('sale_location_flags', { p_pharmacy_id: pharmacyId, p_ticket_ids: ticketIds })
  if (error) failServer('getSaleLocationFlags', error)
  return (data as SaleLocationFlag[] | null) ?? []
}

/** The app refused a mock position: kept for the manager. Never fails the screen. */
export async function reportMockLocation(pharmacyId: string, position: SalePosition | null): Promise<void> {
  try {
    await client().rpc('report_mock_location', { p_pharmacy_id: pharmacyId, p_location: position })
  } catch (error) {
    console.warn('[data:reportMockLocation]', error)
  }
}
