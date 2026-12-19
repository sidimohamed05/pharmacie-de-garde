import { createContext, useContext } from 'react'
import type { ReservationRequests } from './requests'

/** Live reservation requests of the active pharmacy (one subscription, in the shell). */
export const RequestsContext = createContext<ReservationRequests | null>(null)

export function useRequests(): ReservationRequests {
  const value = useContext(RequestsContext)
  if (!value) throw new Error('useRequests must be used inside the pharmacist shell (active member)')
  return value
}
