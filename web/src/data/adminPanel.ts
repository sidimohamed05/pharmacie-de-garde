import { client, failServer } from './client'
import type { SubscriptionState } from './subscriptions'

/* Supervisor panel (089): read-only views, backup, permanent deletion. The server checks the supervisor on every call. */

export type AccountMembership = {
  pharmacy_id: string
  name: string
  role: 'owner' | 'co_owner' | 'worker' | 'viewer'
  status: 'pending' | 'active'
}

/** user id → its pharmacies (accounts without any are absent). */
export async function getAccountMemberships(userIds: string[]): Promise<Record<string, AccountMembership[]>> {
  const { data, error } = await client().rpc('admin_account_memberships', { p_user_ids: userIds })
  if (error) failServer('getAccountMemberships', error)
  return data as Record<string, AccountMembership[]>
}

/** pharmacy id → number of sales and of stock items. */
export async function getPharmacyCounts(pharmacyIds: string[]): Promise<Record<string, { sales: number; items: number }>> {
  const { data, error } = await client().rpc('admin_pharmacy_counts', { p_pharmacy_ids: pharmacyIds })
  if (error) failServer('getPharmacyCounts', error)
  return data as Record<string, { sales: number; items: number }>
}

export type AdminPharmacyOverview = {
  pharmacy_id: string
  name: string
  quartier: string | null
  address: string | null
  phone: string | null
  whatsapp: string | null
  created_at: string
  owner_id: string
  state: SubscriptionState
  ends_at: string | null
  suspended_reason: string | null
  members: { user_id: string; name: string | null; email: string | null; role: 'owner' | 'co_owner' | 'worker'; status: 'pending' | 'active' }[]
  counts: { sales: number; items: number; customers: number; suppliers: number; purchases: number }
  /** The last 30 lines sold. */
  recent_sales: { id: string; sold_at: string; medicine: string; quantity: number; amount: number | null; seller: string | null }[]
  /** The first 200 stock items, by name. */
  stock: { medicine_id: string; medicine: string; quantity: number }[]
}

export async function getPharmacyOverview(pharmacyId: string): Promise<AdminPharmacyOverview> {
  const { data, error } = await client().rpc('admin_pharmacy_overview', { p_pharmacy_id: pharmacyId })
  if (error) failServer('getPharmacyOverview', error)
  return data as AdminPharmacyOverview
}

type Row = Record<string, unknown>

export type PharmacyBackup = { exported_at: string; pharmacy: Row; accounts: Row[]; tables: Record<string, Row[]> }

export async function exportPharmacy(pharmacyId: string): Promise<PharmacyBackup> {
  const { data, error } = await client().rpc('admin_export_pharmacy', { p_pharmacy_id: pharmacyId })
  if (error) failServer('exportPharmacy', error)
  return data as PharmacyBackup
}

/**
 * Deletes the pharmacy and all its data for good, then its photos. `name` must be its exact name.
 * Returns how many photos could not be removed (the data is deleted either way).
 */
export async function deletePharmacy(pharmacyId: string, name: string): Promise<{ filesLeft: number }> {
  const { data, error } = await client().rpc('admin_delete_pharmacy', { p_pharmacy_id: pharmacyId, p_confirm_name: name })
  if (error) failServer('deletePharmacy', error)
  const { files } = data as { files: { bucket: string; name: string }[] }
  let filesLeft = 0
  for (const bucket of new Set(files.map((f) => f.bucket))) {
    const names = files.filter((f) => f.bucket === bucket).map((f) => f.name)
    for (let i = 0; i < names.length; i += 100) {
      const batch = names.slice(i, i + 100)
      const removed = await client().storage.from(bucket).remove(batch)
      if (removed.error) console.error('[data:deletePharmacy] photos not removed', removed.error)
      filesLeft += batch.length - (removed.data?.length ?? 0)
    }
  }
  return { filesLeft }
}

/** `confirm` = the account's e-mail (phone or id when it has none). Error owner_has_pharmacy: delete the pharmacy first. */
export async function deleteAccount(userId: string, confirm: string): Promise<void> {
  const { error } = await client().rpc('admin_delete_account', { p_user_id: userId, p_confirm: confirm })
  if (error) failServer('adminDeleteAccount', error)
}
