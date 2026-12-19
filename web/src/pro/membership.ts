import { createContext, useCallback, useContext, useEffect, useState } from 'react'
import { useAuth } from '../auth/context'
import { getMyMembership, subscribeMyMembership, type Membership } from '../data'

export type { Membership }

const POLL_MS = 15000

export type MembershipState = { membership: Membership | null; loading: boolean; refresh: () => Promise<void> }

/**
 * The signed-in user's pharmacy membership (at most one, see 002).
 * Kept fresh by Realtime on pharmacy_members, plus a slow poll while pending
 * (Realtime does not deliver a DELETE through RLS, e.g. when a request is rejected).
 * Used once, by the pharmacist shell; screens read it with useMembership().
 */
export function useMembershipState(): MembershipState {
  const { user } = useAuth()
  const [membership, setMembership] = useState<Membership | null>(null)
  const [loading, setLoading] = useState(true)

  const load = useCallback(async (userId: string) => {
    try {
      return await getMyMembership(userId)
    } catch {
      return null // logged by the data layer
    }
  }, [])

  const refresh = useCallback(async () => {
    if (!user) return
    setMembership(await load(user.id))
    setLoading(false)
  }, [user, load])

  useEffect(() => {
    if (!user) return
    let active = true
    const apply = (next: Membership | null) => {
      if (!active) return
      setMembership(next)
      setLoading(false)
    }
    void load(user.id).then(apply)
    const unsubscribe = subscribeMyMembership(user.id, () => void load(user.id).then(apply))
    return () => {
      active = false
      unsubscribe()
    }
  }, [user, load])

  const pending = membership?.status === 'pending'
  useEffect(() => {
    if (!pending) return
    const timer = window.setInterval(() => void refresh(), POLL_MS)
    return () => window.clearInterval(timer)
  }, [pending, refresh])

  return { membership, loading, refresh }
}

export const MembershipContext = createContext<MembershipState | null>(null)

/** The membership loaded by the pharmacist shell (every /pro screen is inside it). */
export function useMembership(): MembershipState {
  const value = useContext(MembershipContext)
  if (!value) throw new Error('useMembership must be used inside the pharmacist shell')
  return value
}
