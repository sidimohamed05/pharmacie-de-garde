import { client, fail, failServer, subscribeTable } from './client'
import { isNetworkFailure, isOffline } from './offline/network'
import { DataError, type Unsubscribe } from './types'
import { getMyViewerLinks } from './viewer'

/*
 * Pharmacist side: membership, the pharmacy itself, the team.
 * Server refusals become DataError('rejected') with the server key as message.
 */

/**
 * owner = the original owner (one per pharmacy), co_owner = every power of the owner except the reserved ones
 * (delete the pharmacy, transfer it, invite / promote / demote / remove a co-owner), worker.
 */
export type TeamRole = 'owner' | 'co_owner' | 'worker'

/** Owner or co-owner: sees the profit and the purchase price, manages stock, team, settings, links, subscription. */
export function isManagerRole(role: string | null | undefined): boolean {
  return role === 'owner' || role === 'co_owner'
}

export type Membership = {
  pharmacy_id: string
  /** viewer = a linked viewer account (044, not a team member): sees everything, changes nothing. */
  role: TeamRole | 'viewer'
  status: 'pending' | 'active'
  pharmacy: {
    id: string
    name: string
    quartier: string | null
    address: string | null
    phone: string | null
    whatsapp: string | null
    lat: number | null
    lng: number | null
    maps_url: string | null
    checkin_radius_m: number
    demo_mode: boolean
  }
}

const PHARMACY_COLUMNS = 'id, name, quartier, address, phone, whatsapp, lat, lng, maps_url, checkin_radius_m, demo_mode'

/**
 * Every pharmacy of the account (037: one account, several pharmacies, a role in each), owner first.
 * Pending join requests are included (status 'pending'). A viewer account (044) has no team row: its
 * pharmacies are its active links, given the role « viewer ».
 */
export async function getMyMemberships(userId: string): Promise<Membership[]> {
  // Without a connection: the pharmacies last seen on this device (the selling screen works offline, 050).
  const saved = (): Membership[] | null => {
    try {
      const value = JSON.parse(localStorage.getItem(MEMBERSHIPS_KEY) ?? 'null') as { userId: string; rows: Membership[] } | null
      return value?.userId === userId ? value.rows : null
    } catch {
      return null
    }
  }
  if (isOffline()) {
    const rows = saved()
    if (rows) return rows
  }
  try {
    const rows = await fetchMemberships(userId)
    try {
      localStorage.setItem(MEMBERSHIPS_KEY, JSON.stringify({ userId, rows }))
    } catch {
      // Storage unavailable: online only.
    }
    return rows
  } catch (error) {
    const rows = isNetworkFailure(error) ? saved() : null
    if (rows) return rows
    throw error
  }
}

const MEMBERSHIPS_KEY = 'dawai-memberships'

export function forgetMemberships(): void {
  localStorage.removeItem(MEMBERSHIPS_KEY)
}

async function fetchMemberships(userId: string): Promise<Membership[]> {
  const [team, links] = await Promise.all([
    client()
      .from('pharmacy_members')
      .select(`pharmacy_id, role, status, pharmacy:pharmacies(${PHARMACY_COLUMNS})`)
      .eq('user_id', userId),
    getMyViewerLinks().catch(() => []), // logged by the data layer; a failure must not hide the team
  ])
  if (team.error) fail('getMyMemberships', team.error)
  const rows = (team.data as unknown as Membership[] | null) ?? []
  const linked = links.filter((l) => l.status === 'active').map((l) => l.pharmacy_id)
  if (linked.length > 0) {
    const { data, error } = await client().from('pharmacies').select(PHARMACY_COLUMNS).in('id', linked)
    if (error) fail('getMyMemberships', error)
    for (const pharmacy of (data as unknown as Membership['pharmacy'][] | null) ?? []) {
      rows.push({ pharmacy_id: pharmacy.id, role: 'viewer', status: 'active', pharmacy })
    }
  }
  const rank = (m: Membership) => (m.status === 'active' ? 0 : 1) * 10 + (m.role === 'owner' ? 0 : m.role === 'co_owner' ? 1 : m.role === 'worker' ? 2 : 3)
  return rows.filter((m) => m.pharmacy).sort((a, b) => rank(a) - rank(b) || a.pharmacy.name.localeCompare(b.pharmacy.name))
}

/** The first pharmacy of the account (the active one is chosen by the shell), or null. */
export async function getMyMembership(userId: string): Promise<Membership | null> {
  return (await getMyMemberships(userId))[0] ?? null
}

export type PharmacyOverview = {
  pharmacy_id: string
  name: string
  role: TeamRole | 'viewer'
  state: 'none' | 'trial' | 'active' | 'grace' | 'expired' | 'suspended'
  has_access: boolean
  is_open: boolean
  /** The figures are null when the pharmacy has no paid access (040). */
  sales_today: number | null
  units_today: number | null
  /** Money: owner and viewer only (null for a worker). */
  revenue_today: number | null
  present_now: number | null
  pending_reservations: number | null
}

/** Today's figures of every pharmacy of the account, side by side (037). */
export async function getPharmaciesSummary(): Promise<PharmacyOverview[]> {
  const { data, error } = await client().rpc('my_pharmacies_summary')
  if (error) failServer('getPharmaciesSummary', error)
  return (data as PharmacyOverview[] | null) ?? []
}

export function subscribeMyMembership(userId: string, onChange: () => void): Unsubscribe {
  return subscribeTable(`membership-${userId}`, 'pharmacy_members', `user_id=eq.${userId}`, onChange)
}

/** A worker withdraws their pending join request (RLS: own row). */
export async function cancelJoinRequest(pharmacyId: string, userId: string): Promise<void> {
  const { error } = await client().from('pharmacy_members').delete().eq('pharmacy_id', pharmacyId).eq('user_id', userId)
  if (error) failServer('cancelJoinRequest', error)
}

/** Full name from the profile (null if none). */
export async function getMyFullName(userId: string): Promise<string | null> {
  const { data, error } = await client().from('profiles').select('full_name').eq('id', userId).maybeSingle()
  if (error) fail('getMyFullName', error)
  return (data?.full_name as string | null) ?? null
}

export type PharmacyInput = {
  name: string
  quartier: string
  address: string | null
  /** +222 and 8 digits. */
  phone: string
  whatsapp: string | null
  lat: number
  lng: number
  mapsUrl: string | null
}

/** Creates the pharmacy; the caller becomes its owner. Returns its name and join code. */
export async function createPharmacy(input: PharmacyInput): Promise<{ id: string; name: string; join_code: string }> {
  const { data, error } = await client().rpc('create_pharmacy', {
    p_name: input.name,
    p_quartier: input.quartier,
    p_address: input.address,
    p_phone: input.phone,
    p_whatsapp: input.whatsapp,
    p_lat: input.lat,
    p_lng: input.lng,
    p_maps_url: input.mapsUrl,
  })
  if (error) failServer('createPharmacy', error)
  return data as { id: string; name: string; join_code: string }
}

/** Owner: changes the pharmacy's details (012). */
export async function updatePharmacy(pharmacyId: string, input: PharmacyInput): Promise<void> {
  const { error } = await client().rpc('update_pharmacy', {
    p_pharmacy_id: pharmacyId,
    p_name: input.name,
    p_quartier: input.quartier,
    p_address: input.address,
    p_phone: input.phone,
    p_whatsapp: input.whatsapp,
    p_lat: input.lat,
    p_lng: input.lng,
    p_maps_url: input.mapsUrl,
  })
  if (error) failServer('updatePharmacy', error)
}

/** Owner: clock-in radius and demo mode (004). */
export async function setPharmacySettings(pharmacyId: string, radiusM: number, demoMode: boolean): Promise<void> {
  const { error } = await client().rpc('set_pharmacy_settings', {
    p_pharmacy_id: pharmacyId,
    p_checkin_radius_m: radiusM,
    p_demo_mode: demoMode,
  })
  if (error) failServer('setPharmacySettings', error)
}

/** Sends a join request with the owner's code (PH-XXXX). */
export async function joinPharmacy(code: string): Promise<void> {
  const { error } = await client().rpc('join_pharmacy', { p_code: code })
  if (error) failServer('joinPharmacy', error)
}

/** Owner: the join code (hidden from table reads). */
export async function getJoinCode(pharmacyId: string): Promise<string | null> {
  const { data, error } = await client().rpc('get_join_code', { p_pharmacy_id: pharmacyId })
  if (error) failServer('getJoinCode', error)
  return (data as string | null) ?? null
}

/** Short Google Maps link → coordinates (Edge Function resolve-maps-link). */
export async function resolveMapsLink(url: string): Promise<{ lat: number; lng: number }> {
  const { data, error } = await client().functions.invoke('resolve-maps-link', { body: { url } })
  if (error) {
    if (error.name === 'FunctionsFetchError') throw new DataError('network', error)
    // Non-2xx: the function answers { error: 'no_coordinates' | ... }.
    let key = 'unknown'
    try {
      key = (await (error as { context?: Response }).context?.json())?.error ?? key
    } catch {
      // keep 'unknown'
    }
    throw new DataError('rejected', error, key)
  }
  return data as { lat: number; lng: number }
}

// ---------------------------------------------------------------------------- team

export type Member = {
  user_id: string
  role: TeamRole
  status: 'pending' | 'active'
  created_at: string
  profile: { full_name: string | null; email: string | null } | null
}

/** Owner: every member and join request of the pharmacy, oldest first. */
export async function getMembers(pharmacyId: string): Promise<Member[]> {
  const { data, error } = await client()
    .from('pharmacy_members')
    .select('user_id, role, status, created_at, profile:profiles(full_name, email)')
    .eq('pharmacy_id', pharmacyId)
    .order('created_at')
  if (error) fail('getMembers', error)
  return (data as unknown as Member[] | null) ?? []
}

export function subscribeMembers(pharmacyId: string, onChange: () => void): Unsubscribe {
  return subscribeTable(`members-${pharmacyId}`, 'pharmacy_members', `pharmacy_id=eq.${pharmacyId}`, onChange)
}

/** Owner: accepts a request (the team is owner and workers only: the person becomes a worker). */
export async function approveMember(pharmacyId: string, userId: string): Promise<void> {
  const { error } = await client().rpc('approve_member', { p_pharmacy_id: pharmacyId, p_user_id: userId })
  if (error) failServer('approveMember', error)
}

export async function rejectMember(pharmacyId: string, userId: string): Promise<void> {
  const { error } = await client().rpc('reject_member', { p_pharmacy_id: pharmacyId, p_user_id: userId })
  if (error) failServer('rejectMember', error)
}

// ---------------------------------------------------------------------------- departures (033)

/**
 * Owner: removes an active worker. Their access ends at once, an open shift is closed, their face
 * references are deleted; their past sales and attendance stay. Errors: not_owner, member_not_found,
 * owner_cannot_be_removed.
 */
export async function removeMember(pharmacyId: string, userId: string): Promise<{ name: string | null; checked_out: boolean }> {
  const { data, error } = await client().rpc('remove_member', { p_pharmacy_id: pharmacyId, p_user_id: userId })
  if (error) failServer('removeMember', error)
  return data as { name: string | null; checked_out: boolean }
}

/** A worker leaves the pharmacy (same effect as a removal). Errors: member_not_found, owner_cannot_leave. */
export async function leavePharmacy(pharmacyId: string): Promise<void> {
  const { error } = await client().rpc('leave_pharmacy', { p_pharmacy_id: pharmacyId })
  if (error) failServer('leavePharmacy', error)
}

export type FormerMember = {
  user_id: string | null
  name: string | null
  /** removed by the owner, or left by themself. */
  reason: 'removed' | 'left'
  by_name: string | null
  at: string
  /** In the team again (or asked to join again). */
  back: boolean
}

/** Owner: who left the team, how, by whom and when (most recent first). */
export async function getFormerMembers(pharmacyId: string): Promise<FormerMember[]> {
  const { data, error } = await client().rpc('former_members', { p_pharmacy_id: pharmacyId })
  if (error) failServer('getFormerMembers', error)
  return (data as FormerMember[] | null) ?? []
}

/** Owner: adds an existing pharmacist account by its exact email (a viewer account is refused: viewer_account). */
export async function addWorkerByEmail(
  pharmacyId: string,
  email: string,
  role: 'worker' | 'co_owner' = 'worker',
): Promise<{ full_name: string | null }> {
  const { data, error } = await client().rpc('add_worker_by_email', { p_pharmacy_id: pharmacyId, p_email: email, p_role: role })
  if (error) failServer('addWorkerByEmail', error)
  return (data as { full_name: string | null }) ?? { full_name: null }
}

// ---------------------------------------------------------------------------- phones (030)

/** The signed-in person's own number (+222XXXXXXXX), or null (accounts made before 030). */
export async function getMyPhone(): Promise<string | null> {
  const { data, error } = await client().rpc('my_phone')
  if (error) failServer('getMyPhone', error)
  return (data as string | null) ?? null
}

/** Saves the person's own number (8 local digits or +222…). Refusal: invalid_phone. */
export async function setMyPhone(phone: string): Promise<string> {
  const { data, error } = await client().rpc('set_my_phone', { p_phone: phone })
  if (error) failServer('setMyPhone', error)
  return data as string
}

export type TeamPhone = { user_id: string; phone: string | null; invited: boolean }

/** Owner only: number of every member and join request, and whether the owner invited that number. */
export async function getTeamPhones(pharmacyId: string): Promise<Map<string, TeamPhone>> {
  const { data, error } = await client().rpc('team_phones', { p_pharmacy_id: pharmacyId })
  if (error) failServer('getTeamPhones', error)
  return new Map(((data as TeamPhone[] | null) ?? []).map((row) => [row.user_id, row]))
}

/**
 * Owner: records that this number was invited (the app itself opens WhatsApp; nothing is sent by the
 * server, nobody is added). Refusals: not_owner, invalid_phone, daily_limit_reached.
 */
export async function inviteByPhone(
  pharmacyId: string,
  phone: string,
  role: 'worker' | 'co_owner' = 'worker',
): Promise<{ phone: string; name: string; join_code: string }> {
  const { data, error } = await client().rpc('invite_by_phone', { p_pharmacy_id: pharmacyId, p_phone: phone, p_role: role })
  if (error) failServer('inviteByPhone', error)
  return data as { phone: string; name: string; join_code: string }
}

// ---------------------------------------------------------------------------- co-owner and transfer (044)

/** Original owner only: a worker becomes a co-owner, or a co-owner goes back to worker. Errors: primary_owner_only, member_not_found, invalid_role. */
export async function setMemberRole(pharmacyId: string, userId: string, role: 'worker' | 'co_owner'): Promise<void> {
  const { error } = await client().rpc('set_member_role', { p_pharmacy_id: pharmacyId, p_user_id: userId, p_role: role })
  if (error) failServer('setMemberRole', error)
}

export type OwnershipState = {
  primary_owner_id: string | null
  i_am_primary: boolean
  pending: { id: string; to_user: string; to_name: string | null; created_at: string; i_am_target: boolean } | null
  log: { at: string; action: string; actor: string | null; target: string | null }[]
}

/** Owner or co-owner: who the original owner is, the pending transfer and the journal (50 latest). */
export async function getOwnershipState(pharmacyId: string): Promise<OwnershipState> {
  const { data, error } = await client().rpc('ownership_state', { p_pharmacy_id: pharmacyId })
  if (error) failServer('getOwnershipState', error)
  return data as OwnershipState
}

/** Original owner: proposes the ownership to one of his co-owners. Errors: primary_owner_only, not_co_owner. */
export async function requestOwnershipTransfer(pharmacyId: string, toUserId: string): Promise<void> {
  const { error } = await client().rpc('request_ownership_transfer', { p_pharmacy_id: pharmacyId, p_to_user: toUserId })
  if (error) failServer('requestOwnershipTransfer', error)
}

export async function cancelOwnershipTransfer(pharmacyId: string): Promise<void> {
  const { error } = await client().rpc('cancel_ownership_transfer', { p_pharmacy_id: pharmacyId })
  if (error) failServer('cancelOwnershipTransfer', error)
}

/** The co-owner answers (accept = he becomes the original owner, the former one becomes co-owner). Error: transfer_not_found. */
export async function answerOwnershipTransfer(transferId: string, accept: boolean): Promise<void> {
  const { error } = await client().rpc('answer_ownership_transfer', { p_transfer_id: transferId, p_accept: accept })
  if (error) failServer('answerOwnershipTransfer', error)
}

export type OwnershipOffer = { transfer_id: string; pharmacy_id: string; pharmacy_name: string; from_name: string | null; created_at: string }

/** Transfers waiting for MY answer, across my pharmacies. */
export async function getMyOwnershipOffers(): Promise<OwnershipOffer[]> {
  const { data, error } = await client().rpc('my_ownership_offers')
  if (error) failServer('getMyOwnershipOffers', error)
  return (data as OwnershipOffer[] | null) ?? []
}
