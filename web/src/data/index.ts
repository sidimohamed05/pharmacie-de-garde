// Data layer: every Supabase call of the web app goes through these functions.
export * from './types'
export { configError } from './client'
export {
  getPharmacies,
  getPharmacy,
  getPharmacyStatus,
  getPharmacyStatuses,
  subscribePharmacyStatus,
  subscribePharmacyStatuses,
} from './pharmacies'
export { findMedicineByBarcode, getMedicine, searchMedicines } from './medicines'
export {
  getMedicineAvailability,
  getMedicineStockLevels,
  getPharmacyHours,
  getPharmacyMedicineLevel,
  subscribeMedicineAvailability,
  subscribeMedicineLevel,
} from './availability'
export {
  acceptReservation,
  cancelReservation,
  createReservation,
  getMyReservations,
  getPharmacyReservations,
  getReservation,
  isActiveReservation,
  markReservationCollected,
  RESERVATION_ANSWER_MINUTES,
  RESERVATION_HOLD_MINUTES,
  RESERVATION_MAX_QUANTITY,
  rejectReservation,
  reservationStatusAt,
  subscribeMyReservations,
  subscribePharmacyReservations,
  subscribeReservation,
} from './reservations'
// Offline copy of public citizen data (028).
export { getOfflineSavedAt, isOffline, isUsingSavedData, startOfflineSync, subscribeUsingSavedData, syncOfflineData } from './offline'
// Pharmacist side.
export * from './auth'
export * from './pharmacy'
export * from './stock'
export * from './adminMedicines'
export * from './presence'
export * from './stats'
// Subscriptions: citizen, pharmacist and supervisor (023).
export * from './subscriptions'
// Supervisor side.
export * from './registry'
