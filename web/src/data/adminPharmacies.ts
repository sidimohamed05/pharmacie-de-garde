import { client, failServer } from './client'
import type { SubscriptionState } from './subscriptions'

/* Supervisor: every registered pharmacy, trial / manual subscription / suspension (039). */

export type AdminPharmacyFilter =
  | 'all'
  | 'none'
  | 'trial'
  | 'active'
  | 'expiring'
  | 'grace'
  | 'expired'
  | 'suspended'
  | 'test'
  | 'incomplete'

export type AdminPharmacyMember = { user_id: string; name: string | null; role: 'owner' | 'worker' | 'viewer'; status: 'pending' | 'active' }

export type AdminPharmacyRow = {
  pharmacy_id: string
  name: string | null
  quartier: string | null
  created_at: string
  owner_id: string | null
  owner_name: string | null
  owner_email: string | null
  owner_phone: string | null
  state: SubscriptionState
  ends_at: string | null
  days_left: number | null
  suspended_reason: string | null
  is_test: boolean
  verified: boolean
  special_price_mru: number | null
  members: AdminPharmacyMember[]
}

/** Sign-up without a pharmacy (filter "incomplete"). */
export type AdminIncompleteRow = {
  user_id: string
  state: 'incomplete'
  name: string | null
  quartier: string | null
  owner_name: string | null
  owner_email: string | null
  owner_phone: string | null
  created_at: string
}

export type AdminPharmacyList = { total: number; rows: (AdminPharmacyRow | AdminIncompleteRow)[] }

export function isIncomplete(r: AdminPharmacyRow | AdminIncompleteRow): r is AdminIncompleteRow {
  return r.state === 'incomplete'
}

export async function getAdminPharmacies(search: string, filter: AdminPharmacyFilter, limit = 50, offset = 0): Promise<AdminPharmacyList> {
  const { data, error } = await client().rpc('admin_pharmacies', {
    p_search: search.trim() || null,
    p_filter: filter,
    p_limit: limit,
    p_offset: offset,
  })
  if (error) failServer('getAdminPharmacies', error)
  return data as AdminPharmacyList
}

export async function adminGrantTrial(pharmacyId: string, days: number, reason: string | null): Promise<void> {
  const { error } = await client().rpc('admin_grant_trial', { p_pharmacy_id: pharmacyId, p_days: days, p_reason: reason })
  if (error) failServer('adminGrantTrial', error)
}

/** Manual annual subscription from `start` (YYYY-MM-DD) for one year. */
export async function adminActivate(pharmacyId: string, start: string, reason: string | null): Promise<void> {
  const { error } = await client().rpc('admin_activate', { p_pharmacy_id: pharmacyId, p_start: start, p_reason: reason })
  if (error) failServer('adminActivate', error)
}

export async function adminSuspend(pharmacyId: string, reason: string): Promise<void> {
  const { error } = await client().rpc('admin_suspend', { p_pharmacy_id: pharmacyId, p_reason: reason })
  if (error) failServer('adminSuspend', error)
}

export async function adminUnsuspend(pharmacyId: string, reason: string | null): Promise<void> {
  const { error } = await client().rpc('admin_unsuspend', { p_pharmacy_id: pharmacyId, p_reason: reason })
  if (error) failServer('adminUnsuspend', error)
}

export async function adminSetTest(pharmacyId: string, isTest: boolean, reason: string | null): Promise<void> {
  const { error } = await client().rpc('admin_set_test', { p_pharmacy_id: pharmacyId, p_is_test: isTest, p_reason: reason })
  if (error) failServer('adminSetTest', error)
}

export type AdminAccount = {
  user_id: string
  name: string | null
  email: string | null
  phone: string | null
  created_at: string
  pharmacies: {
    pharmacy_id: string
    name: string
    quartier: string | null
    role: 'owner' | 'worker' | 'viewer'
    status: 'pending' | 'active'
    state: SubscriptionState
    ends_at: string | null
    is_test: boolean
  }[]
}

export async function getAdminAccount(userId: string): Promise<AdminAccount> {
  const { data, error } = await client().rpc('admin_account', { p_user_id: userId })
  if (error) failServer('getAdminAccount', error)
  return data as AdminAccount
}

export type AdminDashboard = {
  total: number
  counts: Record<'none' | 'trial' | 'active' | 'grace' | 'expired' | 'suspended', number>
  new_this_month: number
  incomplete_signups: number
  expiring: {
    pharmacy_id: string
    name: string
    quartier: string | null
    state: SubscriptionState
    ends_at: string
    days_left: number
    owner_name: string | null
    owner_phone: string | null
    whatsapp: string | null
  }[]
  pending_payments: number
  pending_list: { id: string; pharmacy_id: string; pharmacy_name: string; amount_mru: number; months: number | null; method: string | null; created_at: string }[]
}

export async function getAdminDashboard(): Promise<AdminDashboard> {
  const { data, error } = await client().rpc('admin_dashboard')
  if (error) failServer('getAdminDashboard', error)
  return data as AdminDashboard
}
