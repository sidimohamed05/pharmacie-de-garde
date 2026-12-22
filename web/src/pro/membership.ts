import { createContext, useCallback, useContext, useEffect, useState } from 'react'
import { useAuth } from '../auth/context'
import { getMyMembership, onMembershipLost, subscribeMyMembership, type Membership } from '../data'

export type { Membership }

const POLL_MS = 15000

export type MembershipState = { membership: Membership | null; loading: boolean; refresh: () => Promise<void> }

/**
 * The signed-in user's pharmacy membership (at most one, see 002).
 * Kept fresh by Realtime on pharmacy_members, plus a slow poll while pending
 * (Realtime does not deliver a DELETE through RLS, e.g. when a request is rejected); read again
 * when the server answers « not a member » and when the app comes back to the front.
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
    const reload = () => void load(user.id).then(apply)
    reload()
    const unsubscribe = subscribeMyMembership(user.id, reload)
    // Removed from the team (033): Realtime does not deliver that DELETE through RLS, so the
    // membership is read again when the server says « not a member » and when the app comes back.
    const stopLost = onMembershipLost(reload)
    const onVisible = () => {
      if (document.visibilityState === 'visible') reload()
    }
    document.addEventListener('visibilitychange', onVisible)
    return () => {
      active = false
      unsubscribe()
      stopLost()
      document.removeEventListener('visibilitychange', onVisible)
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
