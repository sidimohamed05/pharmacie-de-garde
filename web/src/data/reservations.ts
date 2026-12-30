import type { SalePosition } from '../lib/saleLocation'
import { channelName, client, fail, failRpc, failServer, isInvalidId } from './client'
import {
  DataError,
  RESERVATION_ERROR_CODES,
  type NewReservation,
  type Reservation,
  type ReservationStatus,
  type Unsubscribe,
} from './types'

/*
 * Reservations (014, 015, manufacturer: 022).
 * A citizen has no account: the first reservation creates an anonymous Supabase user, kept
 * on this device (same storage as the Supabase session). Pharmacists use their own account.
 * The server decides everything (limits, expiry, stock); the client only shows it.
 */

const COLUMNS =
  'id, code, effective_status, pharmacy_id, pharmacy_name, pharmacy_phone, pharmacy_quartier, pharmacy_lat, pharmacy_lng, pharmacy_maps_url, ' +
  'medicine_id, medicine_name, medicine_dci, medicine_form, medicine_holder, quantity, customer_name, customer_phone, note, reject_reason, ' +
  'created_at, accepted_at, expires_at, rejected_at, cancelled_at, collected_at, returned_at'

type Row = {
  id: string
  code: string
  effective_status: ReservationStatus
  pharmacy_id: string
  pharmacy_name: string
  pharmacy_phone: string | null
  pharmacy_quartier: string | null
  pharmacy_lat: number | null
  pharmacy_lng: number | null
  pharmacy_maps_url: string | null
  medicine_id: string
  medicine_name: string
  medicine_dci: string | null
  medicine_form: string | null
  medicine_holder: string | null
  quantity: number
  customer_name: string
  customer_phone: string
  note: string | null
  reject_reason: string | null
  created_at: string
  accepted_at: string | null
  expires_at: string | null
  rejected_at: string | null
  cancelled_at: string | null
  collected_at: string | null
  /** 067: collected, then given back (all or part of it). */
  returned_at?: string | null
}

function toReservation(r: Row): Reservation {
  return {
    id: r.id,
    code: r.code,
    status: r.effective_status,
    pharmacy: {
      id: r.pharmacy_id,
      name: r.pharmacy_name,
      phone: r.pharmacy_phone,
      quartier: r.pharmacy_quartier,
      lat: r.pharmacy_lat,
      lng: r.pharmacy_lng,
      maps_url: r.pharmacy_maps_url,
    },
    medicine: { id: r.medicine_id, name: r.medicine_name, dci: r.medicine_dci, form: r.medicine_form, holder: r.medicine_holder },
    quantity: r.quantity,
    customer_name: r.customer_name,
    customer_phone: r.customer_phone,
    note: r.note,
    reject_reason: r.reject_reason,
    created_at: r.created_at,
    accepted_at: r.accepted_at,
    expires_at: r.expires_at,
    rejected_at: r.rejected_at,
    cancelled_at: r.cancelled_at,
    collected_at: r.collected_at,
    returned_at: r.returned_at,
  }
}

/** Mirrors of the server settings (014/015), for texts only: the server enforces them. */
export const RESERVATION_ANSWER_MINUTES = 30
export const RESERVATION_HOLD_MINUTES = 45
export const RESERVATION_MAX_QUANTITY = 3

/** Pending or accepted: the citizen can still cancel, the pharmacy still has to act. */
export function isActiveReservation(status: ReservationStatus): boolean {
  return status === 'pending' || status === 'accepted'
}

/**
 * Status at `now`: the server computes "expired" when the row is read, but nothing is sent
 * when the deadline passes, so a screen left open applies the same rule itself.
 */
export function reservationStatusAt(r: Pick<Reservation, 'status' | 'expires_at'>, now: number): ReservationStatus {
  if (isActiveReservation(r.status) && r.expires_at && Date.parse(r.expires_at) <= now) return 'expired'
  return r.status
}

// ---------------------------------------------------------------------------- session

/** Id of the signed-in user (anonymous citizen or pharmacist), or null. Reads local storage only. */
async function currentUserId(): Promise<string | null> {
  const { data } = await client().auth.getSession()
  return data.session?.user.id ?? null
}

/**
 * The citizen's identity for reservations: the current session if there is one (anonymous
 * citizen, or a pharmacist reserving for themselves), otherwise a new anonymous user.
 */
async function ensureSession(): Promise<string> {
  const existing = await currentUserId()
  if (existing) return existing
  const { data, error } = await client().auth.signInAnonymously()
  if (error) {
    if (error.code === 'anonymous_provider_disabled') throw new DataError('anonymous_disabled', error)
    fail('ensureSession', error)
  }
  if (!data.user) throw new DataError('unknown')
  return data.user.id
}

// ---------------------------------------------------------------------------- citizen

/**
 * Sends a reservation request to an open pharmacy. Returns its id and code (DW-XXXX).
 * `clientKey` (028): the same key sent again returns the first reservation instead of a new one
 * (requests saved without a connection, see offline/outbox.ts).
 */
export async function createReservation(input: NewReservation, clientKey?: string): Promise<{ id: string; code: string }> {
  await ensureSession()
  const { data, error } = await client().rpc('create_reservation', {
    p_pharmacy_id: input.pharmacyId,
    p_medicine_id: input.medicineId,
    p_quantity: input.quantity,
    p_name: input.name,
    p_phone: input.phone,
    p_note: input.note?.trim() ? input.note.trim() : null,
    ...(clientKey ? { p_client_key: clientKey } : {}),
  })
  if (error) failRpc('createReservation', error, RESERVATION_ERROR_CODES)
  const { id, code } = data as { id: string; code: string }
  return { id, code }
}

/** The citizen cancels their own reservation (pending, or accepted and not expired). */
export async function cancelReservation(id: string): Promise<void> {
  const { error } = await client().rpc('cancel_reservation', { p_reservation_id: id })
  if (error) failRpc('cancelReservation', error, RESERVATION_ERROR_CODES)
}

/** One reservation, if the current user may see it (its citizen or the pharmacy's members). */
export async function getReservation(id: string): Promise<Reservation | null> {
  if (!(await currentUserId())) return null
  const { data, error } = await client().from('reservation_details').select(COLUMNS).eq('id', id).maybeSingle()
  if (isInvalidId(error)) return null
  if (error) fail('getReservation', error)
  return data ? toReservation(data as unknown as Row) : null
}

/** Calls `onChange` when this reservation changes (accepted, rejected, collected…). */
export function subscribeReservation(id: string, onChange: () => void): Unsubscribe {
  const supabase = client()
  const channel = supabase
    .channel(channelName(`reservation-${id}`))
    .on('postgres_changes', { event: 'UPDATE', schema: 'public', table: 'reservations', filter: `id=eq.${id}` }, () => onChange())
    .subscribe()
  return () => void supabase.removeChannel(channel)
}

/** The reservations this device made, newest first. Empty without a session. */
export async function getMyReservations(): Promise<Reservation[]> {
  const uid = await currentUserId()
  if (!uid) return []
  const { data, error } = await client()
    .from('reservation_details')
    .select(COLUMNS)
    .eq('user_id', uid) // a pharmacist also sees their pharmacy's: keep only their own
    .order('created_at', { ascending: false })
    .limit(50)
  if (error) fail('getMyReservations', error)
  return ((data as unknown as Row[] | null) ?? []).map(toReservation)
}

/** Calls `onChange` when one of this device's reservations changes. */
export function subscribeMyReservations(onChange: () => void): Unsubscribe {
  const supabase = client()
  let channel: ReturnType<typeof supabase.channel> | null = null
  let stopped = false
  void currentUserId().then((uid) => {
    if (!uid || stopped) return
    channel = supabase
      .channel(channelName(`my-reservations-${uid}`))
      .on('postgres_changes', { event: '*', schema: 'public', table: 'reservations', filter: `user_id=eq.${uid}` }, () => onChange())
      .subscribe()
  })
  return () => {
    stopped = true
    if (channel) void supabase.removeChannel(channel)
  }
}

// ---------------------------------------------------------------------------- pharmacy

/** How far back the pharmacy's list goes (active ones are always recent: 30 + 45 min at most). */
const PHARMACY_HISTORY_HOURS = 24

/** The pharmacy's reservations of the last 24 h, newest first (active members only, RLS). */
export async function getPharmacyReservations(pharmacyId: string): Promise<Reservation[]> {
  const since = new Date(Date.now() - PHARMACY_HISTORY_HOURS * 3600_000).toISOString()
  const { data, error } = await client()
    .from('reservation_details')
    .select(COLUMNS)
    .eq('pharmacy_id', pharmacyId)
    .gte('created_at', since)
    .order('created_at', { ascending: false })
    .limit(200)
  if (isInvalidId(error)) return []
  if (error) fail('getPharmacyReservations', error)
  return ((data as unknown as Row[] | null) ?? []).map(toReservation)
}

/**
 * Calls `onChange` on any change to the pharmacy's reservations, and `onNew` with the id of
 * each new request as it arrives (for the alert). Also calls `onChange` each time the channel
 * (re)connects: changes made while it was down are not sent again.
 */
export function subscribePharmacyReservations(pharmacyId: string, onChange: () => void, onNew?: (id: string) => void): Unsubscribe {
  const supabase = client()
  const filter = `pharmacy_id=eq.${pharmacyId}`
  const channel = supabase
    .channel(channelName(`pharmacy-reservations-${pharmacyId}`))
    .on('postgres_changes', { event: 'INSERT', schema: 'public', table: 'reservations', filter }, (payload) => {
      onNew?.((payload.new as { id: string }).id)
      onChange()
    })
    .on('postgres_changes', { event: 'UPDATE', schema: 'public', table: 'reservations', filter }, () => onChange())
    .subscribe((status, error) => {
      if (status === 'SUBSCRIBED') onChange()
      else if (status !== 'CLOSED') console.warn('[data:subscribePharmacyReservations]', status, error)
    })
  return () => void supabase.removeChannel(channel)
}

/** Member: accept a pending request; the medicine is held 45 min. Returns the new deadline. */
export async function acceptReservation(id: string): Promise<{ expires_at: string }> {
  const { data, error } = await client().rpc('accept_reservation', { p_reservation_id: id })
  if (error) failRpc('acceptReservation', error, RESERVATION_ERROR_CODES)
  return data as { expires_at: string }
}

/** Member: refuse a pending or accepted reservation, with a reason the citizen will read. */
export async function rejectReservation(id: string, reason: string): Promise<void> {
  const { error } = await client().rpc('reject_reservation', { p_reservation_id: id, p_reason: reason })
  if (error) failRpc('rejectReservation', error, RESERVATION_ERROR_CODES)
}

/**
 * Member: the citizen picked it up (086). The server checks the code, or keeps the reason given for
 * handing over without it, takes the boxes out of the stock and records the sale with the method.
 * `paid: false`: the medicine has no sale price, no money was recorded.
 * Errors: wrong_code, invalid_reason, method_not_enabled, and the position rule's (059).
 */
export async function collectReservation(
  id: string,
  input: { method: string; code: string | null; noCodeReason: string | null; location: SalePosition | null; device: string | null },
): Promise<{ paid: boolean }> {
  const { data, error } = await client().rpc('collect_reservation', {
    p_reservation_id: id,
    p_method: input.method,
    p_code: input.code,
    p_no_code_reason: input.noCodeReason,
    p_location: input.location,
    p_device: input.device,
  })
  if (!error) return data as { paid: boolean }
  // 059: the position rule answers with its own keys.
  if (/^(sale_location_required|location_stale|location_inaccurate|mock_location|outside_pharmacy)$/.test(error.message)) {
    failServer('collectReservation', error)
  }
  failRpc('collectReservation', error, RESERVATION_ERROR_CODES)
}

/** After the hand-over: the method(s) paid with; « without code » is only sent to owner, co-owner and viewer. */
export type ReservationHandover = {
  id: string
  methods: string[]
  no_code: { reason: string; by: string | null; at: string } | null
}

export async function getReservationHandovers(pharmacyId: string): Promise<ReservationHandover[]> {
  const { data, error } = await client().rpc('reservation_handovers', { p_pharmacy_id: pharmacyId })
  if (error) failServer('getReservationHandovers', error)
  return (data as ReservationHandover[] | null) ?? []
}
