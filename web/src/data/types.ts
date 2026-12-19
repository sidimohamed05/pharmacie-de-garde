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
}

/** Error codes a data function can throw (stable, shared with Flutter). */
export type DataErrorCode = 'not_configured' | 'network' | 'unknown'

export class DataError extends Error {
  readonly code: DataErrorCode
  constructor(code: DataErrorCode, cause?: unknown) {
    super(code)
    this.name = 'DataError'
    this.code = code
    this.cause = cause
  }
}

/** Call to stop a live subscription. */
export type Unsubscribe = () => void
