import { client, fail, failServer } from './client'

/*
 * Subscriptions (023). The server stores the end date and computes the state when it is read.
 * Every number (price, days, reminders) comes from the server: private.subscription_settings.
 */

export type SubscriptionStatus = 'trial' | 'paid' | 'expired'

/** 038: none = never paid; grace = just ended, still working; suspended = by a supervisor. */
export type SubscriptionState = 'none' | 'trial' | 'active' | 'grace' | 'expired' | 'suspended'

/** What the citizen side needs to know about a pharmacy. */
export type PharmacyServices = {
  /** Its stock is shown and it takes reservations (subscription running). */
  stock_online: boolean
  /** Checked by a supervisor, and subscription running. */
  verified: boolean
}

type ServicesRow = PharmacyServices & { pharmacy_id: string }

/**
 * Services of every pharmacy, or of one. Never fails: the list of pharmacies matters more than a badge,
 * and the server refuses by itself what is closed.
 */
export async function getPharmacyServices(pharmacyId?: string): Promise<Map<string, PharmacyServices>> {
  const query = client().rpc('get_pharmacy_services')
  const { data, error } = await (pharmacyId ? query.eq('pharmacy_id', pharmacyId) : query)
  if (error) {
    console.error('[data:getPharmacyServices]', error)
    return new Map()
  }
  return new Map(((data as ServicesRow[] | null) ?? []).map(({ pharmacy_id, ...s }) => [pharmacy_id, s]))
}

export const DEFAULT_SERVICES: PharmacyServices = { stock_online: true, verified: false }

// ---------------------------------------------------------------------------- pharmacist

export type MySubscription = {
  status: SubscriptionStatus
  state: SubscriptionState
  /** The paid features work (trial, active, grace). Decided by the server. */
  has_access: boolean
  grace_days: number
  grace_days_left: number | null
  /** Owner only. */
  suspended_reason: string | null
  ends_at: string
  /** Rounded up; 0 when it has ended. */
  days_left: number
  verified: boolean
  /** Annual price: the owner only (null for a worker). */
  price_mru: number | null
  period_days: number
  /** Days before the end when the pharmacist is reminded, e.g. [7, 3, 1]. */
  reminder_days: number[]
  contact_whatsapp: string | null
}

/** Active members of the pharmacy. */
export async function getMySubscription(pharmacyId: string): Promise<MySubscription | null> {
  const { data, error } = await client().rpc('my_subscription', { p_pharmacy_id: pharmacyId })
  if (error) fail('getMySubscription', error)
  return (data as MySubscription | null) ?? null
}

export type RedeemResult =
  | { result: 'ok'; days: number; ends_at: string }
  | { result: 'wrong_code'; attempts_left: number }
  | { result: 'too_many_attempts'; retry_at: string }
  | { result: 'code_used' | 'code_expired' | 'code_cancelled' }

/** Owner: adds the days of an activation code. A wrong code is an answer, not an error. */
export async function redeemActivationCode(pharmacyId: string, code: string): Promise<RedeemResult> {
  const { data, error } = await client().rpc('redeem_activation_code', { p_pharmacy_id: pharmacyId, p_code: code })
  if (error) failServer('redeemActivationCode', error)
  return data as RedeemResult
}

// ---------------------------------------------------------------------------- supervisor

export type AdminSubscription = {
  pharmacy_id: string
  name: string
  quartier: string | null
  phone: string | null
  owner_name: string | null
  owner_email: string | null
  status: SubscriptionStatus
  ends_at: string
  days_left: number
  verified_at: string | null
  /** Special annual price set for this pharmacy (null: the default price applies). */
  special_price_mru: number | null
  /** Annual price that applies to this pharmacy. */
  price_mru: number
  /** A code not used yet and still valid (its number, never the code). */
  waiting_code: { number: number; expires_at: string } | null
}

export type AdminSubscriptions = {
  /** price_mru = default annual price. */
  settings: { price_mru: number; period_days: number; trial_days: number; code_valid_days: number }
  pharmacies: AdminSubscription[]
}

export async function getAdminSubscriptions(): Promise<AdminSubscriptions> {
  const { data, error } = await client().rpc('admin_subscriptions')
  if (error) failServer('getAdminSubscriptions', error)
  return data as AdminSubscriptions
}

export type NewActivationCode = { number: number; code: string; days: number; price_mru: number; expires_at: string }

/** The only time the code is readable. Cancels the unused code of this pharmacy, if any. */
export async function createActivationCode(pharmacyId: string): Promise<NewActivationCode> {
  const { data, error } = await client().rpc('create_activation_code', { p_pharmacy_id: pharmacyId })
  if (error) failServer('createActivationCode', error)
  return data as NewActivationCode
}

export async function setPharmacyVerified(pharmacyId: string, verified: boolean): Promise<void> {
  const { error } = await client().rpc('set_pharmacy_verified', { p_pharmacy_id: pharmacyId, p_verified: verified })
  if (error) failServer('setPharmacyVerified', error)
}

/** Supervisor: special annual price of one pharmacy (null: back to the default price). Refusal: invalid_price. */
export async function setPharmacyPrice(pharmacyId: string, price: number | null): Promise<void> {
  const { error } = await client().rpc('admin_set_pharmacy_price', { p_pharmacy_id: pharmacyId, p_price: price })
  if (error) failServer('setPharmacyPrice', error)
}

export type ActivationCode = {
  number: number
  pharmacy_name: string
  days: number
  price_mru: number
  created_at: string
  expires_at: string
  used_at: string | null
  created_by: string | null
  used_by: string | null
  status: 'waiting' | 'used' | 'expired' | 'cancelled'
}

/** Rows per page of the two lists below. */
export const ADMIN_PAGE = 50

/** Newest first. */
export async function getActivationCodes(offset = 0): Promise<ActivationCode[]> {
  const { data, error } = await client().rpc('admin_activation_codes', { p_limit: ADMIN_PAGE, p_offset: offset })
  if (error) failServer('getActivationCodes', error)
  return (data as ActivationCode[] | null) ?? []
}

export const ADMIN_ACTIONS = [
  'code_created',
  'pharmacy_verified',
  'pharmacy_unverified',
  'registry_uploaded',
  'registry_applied',
  'registry_deleted',
  'registry_line',
  'registry_medicine',
  'medicine_hidden',
  'medicine_shown',
  'medicine_merged',
  'payment_confirmed',
  'payment_rejected',
  'payment_settings',
  'member_removed',
  'member_left',
  'grant_trial',
  'activate_subscription',
  'suspend',
  'unsuspend',
  'set_test',
  'pharmacy_price',
  'set_account_kind',
  'link_viewer',
  'unlink_viewer',
  'barcode_set',
  'barcode_delete',
  'pricing_defaults',
  'private_product_approve',
  'private_product_merge',
  'private_product_reject',
  'registry_cleared',
  'sales_partitions_added',
  'pharmacy_exported',
  'pharmacy_deleted',
  'account_deleted',
  'login_locked',
] as const
export type AdminAction = (typeof ADMIN_ACTIONS)[number]

export type AdminLogEntry = {
  id: number
  at: string
  /** null: done from the SQL Editor. */
  admin_name: string | null
  action: AdminAction
  target: string | null
  details: { number?: number; line?: number; decision?: string | null; into?: string; pharmacies?: number; minutes?: number; ip?: string }
}

/** Every action of the supervisors, newest first. */
export async function getAdminJournal(offset = 0): Promise<AdminLogEntry[]> {
  const { data, error } = await client().rpc('admin_journal', { p_limit: ADMIN_PAGE, p_offset: offset })
  if (error) failServer('getAdminJournal', error)
  return (data as AdminLogEntry[] | null) ?? []
}
