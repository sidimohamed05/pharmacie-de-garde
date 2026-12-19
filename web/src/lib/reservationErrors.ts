import { DataError } from '../data'
import type { Messages } from '../i18n/ar'

/** A data-layer error from the reservation functions → translated sentence. */
export function reservationErrorMessage(error: unknown, t: Messages): string {
  if (error instanceof DataError && error.code in t.reservationErrors) {
    return t.reservationErrors[error.code as keyof Messages['reservationErrors']]
  }
  return t.reservationErrors.unknown
}
