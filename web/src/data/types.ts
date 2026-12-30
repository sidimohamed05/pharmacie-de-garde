/*
 * Data contracts shared by every client (web now, Flutter later).
 * Field names follow the database columns; the UI never sees a stock quantity.
 */

export type Pharmacy = {
  id: string
  name: string
  quartier: string | null
  address: string | null
  phone: string | null
  whatsapp: string | null
  lat: number | null
  lng: number | null
  maps_url: string | null
  is_demo: boolean
  /** Checked by a supervisor, and subscription running (023). */
  verified: boolean
  /** Its stock is shown and it takes reservations (subscription running, 023). */
  stock_online: boolean
}

export type PharmacyStatus = {
  pharmacy_id: string
  is_open: boolean
  on_duty_today: boolean
  updated_at: string
}

export type Medicine = {
  id: string
  name: string
  dci: string | null
  form: string | null
  /** Manufacturer (holder of the marketing authorisation), when the registry gives it. */
  holder?: string | null
}

/** Answer of the general search. */
export type FoundMedicine = Medicine & {
  /** At least one pharmacy has it, open or not. */
  available: boolean
  /** Several manufacturers have this name and form: the manufacturer must be shown. */
  namesake: boolean
  source: MedicineSource
}

/**
 * registry: national registry (or reviewed catalog). pharmacy: added by a pharmacy, not in the
 * registry, shown at once (026), never an official price.
 */
export type MedicineSource = 'registry' | 'pharmacy'

/** One medicine with its official price (national registry). */
export type MedicineDetails = Medicine & {
  /** MRU. */
  official_price: number | null
  /** 'in' / 'out' of the current registry; null = never was in it. */
  registry_status: 'in' | 'out' | null
  /** Edition of the price ("2026-03-01"), or null. */
  price_date: string | null
  source: MedicineSource
}

/**
 * Error keys raised by the reservation RPCs (014, 015) and by the anonymous sign-in.
 * Same keys as the server: stable, shared with Flutter.
 */
export const RESERVATION_ERROR_CODES = [
  'anonymous_disabled', // anonymous sign-in is off in Supabase
  'anonymous_not_allowed',
  'not_authenticated',
  'invalid_quantity',
  'invalid_name',
  'invalid_phone',
  'invalid_note',
  'invalid_reason',
  'pharmacy_not_found',
  'demo_pharmacy',
  'pharmacy_closed',
  'medicine_not_found',
  'out_of_stock',
  'too_many_active',
  'not_found',
  'not_member',
  'not_active',
  'not_pending',
  'not_accepted',
  'reservation_expired',
  'wrong_code', // 086
  'method_not_enabled',
  'insufficient_stock',
  'not_in_stock_list',
  'reservations_unavailable', // subscription ended (023)
] as const
export type ReservationErrorCode = (typeof RESERVATION_ERROR_CODES)[number]

/** Error codes a data function can throw (stable, shared with Flutter). */
/**
 * 'rejected': the server refused with a stable key (e.g. 'not_owner'), kept in `message`.
 * 'auth': a Supabase Auth error, kept in `cause` (see auth/errors.ts).
 */
export type DataErrorCode = 'not_configured' | 'network' | 'unknown' | 'rejected' | 'auth' | ReservationErrorCode

export class DataError extends Error {
  readonly code: DataErrorCode
  /** Extra detail sent by the server (e.g. 'row 3' for a bulk import). */
  readonly details: string | null
  constructor(code: DataErrorCode, cause?: unknown, message?: string) {
    super(message ?? code)
    this.name = 'DataError'
    this.code = code
    this.cause = cause
    const details = (cause as { details?: unknown } | null)?.details
    this.details = typeof details === 'string' ? details : null
  }
}

/** Call to stop a live subscription. */
export type Unsubscribe = () => void

/** Public stock level of a medicine in a pharmacy (never a quantity): > 3 available, 1–3 low. */
export type StockLevel = 'available' | 'low'

/** An open pharmacy that has the medicine (get_medicine_availability, 013). */
export type PharmacyWithMedicine = Pharmacy & {
  on_duty_today: boolean
  level: StockLevel
  /** End of the current shift (ISO), when a schedule gives it. */
  open_until: string | null
  /** The pharmacy's own price of THIS medicine (036); null/absent: not set (or an older saved copy). */
  sale_price?: number | null
  /** Set when this comes from the copy saved on the phone (no connection): when it was seen (ISO). */
  cached_at?: string
}

/**
 * One medicine in one pharmacy (get_pharmacy_medicine_level, 025): `out` also when the pharmacy
 * does not carry it. level null = the pharmacy does not show its stock (subscription ended, 023).
 */
export type PharmacyMedicineLevel = {
  level: StockLevel | 'out' | null
  stock_online: boolean
  /** The pharmacy's own price of this medicine when it has it (036). */
  sale_price?: number | null
  /** Set when this comes from the copy saved on the phone (no connection): when it was seen (ISO). */
  cached_at?: string
}

/** An opening slot of today (get_pharmacy_hours, 025), ISO timestamps. */
export type OpeningHours = { starts_at: string; ends_at: string; is_garde: boolean }

/** Status as everyone sees it: pending or accepted past expires_at = expired (computed, no cron). */
export type ReservationStatus = 'pending' | 'accepted' | 'rejected' | 'cancelled' | 'collected' | 'expired'

/** A reservation, with its pharmacy and medicine (view reservation_details, 014/015/022). */
export type Reservation = {
  id: string
  code: string
  /** Status as read from the server (already "expired" when past expires_at). */
  status: ReservationStatus
  pharmacy: { id: string; name: string; phone: string | null; quartier: string | null; lat: number | null; lng: number | null; maps_url: string | null }
  /** holder: the manufacturer, when known. The same name and form may exist from several. */
  medicine: { id: string; name: string; dci: string | null; form: string | null; holder: string | null }
  quantity: number
  customer_name: string
  customer_phone: string
  note: string | null
  reject_reason: string | null
  created_at: string
  accepted_at: string | null
  /** Pending: answer deadline (30 min). Accepted: end of the hold (45 min). */
  expires_at: string | null
  rejected_at: string | null
  cancelled_at: string | null
  collected_at: string | null
  /** 067: collected, then given back (all or part of it). */
  returned_at?: string | null
}

export type NewReservation = {
  pharmacyId: string
  medicineId: string
  quantity: number
  name: string
  /** 8 digits, without +222. */
  phone: string
  note?: string
}
