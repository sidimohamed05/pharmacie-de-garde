import { createContext, useCallback, useContext, useEffect, useState } from 'react'
import { useAuth } from '../auth/context'
import { getMyMemberships, onMembershipLost, subscribeMyMembership, type Membership } from '../data'

export type { Membership }

const POLL_MS = 15000

const ACTIVE_KEY = 'dawai-active-pharmacy'
const ACTIVE_EVENT = 'dawai-active-pharmacy-changed'

function savedActive(): string | null {
  try {
    return localStorage.getItem(ACTIVE_KEY)
  } catch {
    return null
  }
}

/** Remembers, on this device, which pharmacy the person is working in (037). */
export function rememberActivePharmacy(pharmacyId: string): void {
  try {
    localStorage.setItem(ACTIVE_KEY, pharmacyId)
    window.dispatchEvent(new Event(ACTIVE_EVENT)) // a notification tap switches pharmacy while the app is open
  } catch {
    // Storage unavailable: the choice lasts until the page closes.
  }
}

/** The pharmacy to work in: the remembered one if still a member there, else the first active, else the first. */
export function pickActive(all: Membership[], wanted: string | null): Membership | null {
  return all.find((m) => m.pharmacy_id === wanted && m.status === 'active') ?? all.find((m) => m.status === 'active') ?? all[0] ?? null
}

export type MembershipState = {
  /** The pharmacy the person is working in right now (kept on this device). */
  membership: Membership | null
  /** Every pharmacy of the account (037). */
  memberships: Membership[]
  /** Switches the active pharmacy. */
  setActive: (pharmacyId: string) => void
  loading: boolean
  refresh: () => Promise<void>
}

/**
 * The signed-in user's pharmacies (037: several, a role in each) and the one in use on this device.
 * Kept fresh by Realtime on pharmacy_members, plus a slow poll while pending
 * (Realtime does not deliver a DELETE through RLS, e.g. when a request is rejected); read again
 * when the server answers « not a member » and when the app comes back to the front.
 * Used once, by the pharmacist shell; screens read it with useMembership().
 */
export function useMembershipState(): MembershipState {
  const { user } = useAuth()
  const [all, setAll] = useState<Membership[]>([])
  const [activeId, setActiveId] = useState<string | null>(savedActive)
  const [loading, setLoading] = useState(true)
  useEffect(() => {
    const sync = () => setActiveId(savedActive())
    window.addEventListener(ACTIVE_EVENT, sync)
    return () => window.removeEventListener(ACTIVE_EVENT, sync)
  }, [])

  const load = useCallback(async (userId: string) => {
    try {
      return await getMyMemberships(userId)
    } catch {
      return [] // logged by the data layer
    }
  }, [])

  const refresh = useCallback(async () => {
    if (!user) return
    setAll(await load(user.id))
    setLoading(false)
  }, [user, load])

  const setActive = useCallback((pharmacyId: string) => {
    rememberActivePharmacy(pharmacyId)
    setActiveId(pharmacyId)
  }, [])

  useEffect(() => {
    if (!user) return
    let active = true
    const apply = (next: Membership[]) => {
      if (!active) return
      setAll(next)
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

  const membership = pickActive(all, activeId)
  const pending = membership?.status === 'pending'
  useEffect(() => {
    if (!pending) return
    const timer = window.setInterval(() => void refresh(), POLL_MS)
    return () => window.clearInterval(timer)
  }, [pending, refresh])

  return { membership, memberships: all, setActive, loading, refresh }
}

export const MembershipContext = createContext<MembershipState | null>(null)

/** The membership loaded by the pharmacist shell (every /pro screen is inside it). */
export function useMembership(): MembershipState {
  const value = useContext(MembershipContext)
  if (!value) throw new Error('useMembership must be used inside the pharmacist shell')
  return value
}
