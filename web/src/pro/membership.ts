import { useCallback, useEffect, useState } from 'react'
import { useAuth } from '../auth/context'
import { supabase } from '../lib/supabase'

export type Membership = {
  pharmacy_id: string
  role: 'owner' | 'worker'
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

const POLL_MS = 15000

async function fetchMembership(userId: string): Promise<Membership | null> {
  const { data, error } = await supabase
    .from('pharmacy_members')
    .select('pharmacy_id, role, status, pharmacy:pharmacies(id, name, quartier, address, phone, whatsapp, lat, lng, maps_url, checkin_radius_m, demo_mode)')
    .eq('user_id', userId)
    .maybeSingle()
  if (error) console.error('[membership]', error)
  return (data as Membership | null) ?? null
}

/**
 * The signed-in user's pharmacy membership (at most one, see 002).
 * Kept fresh by Realtime on pharmacy_members, plus a slow poll while pending
 * (Realtime does not deliver a DELETE through RLS, e.g. when a request is rejected).
 */
export function useMembership() {
  const { user } = useAuth()
  const [membership, setMembership] = useState<Membership | null>(null)
  const [loading, setLoading] = useState(true)

  const refresh = useCallback(async () => {
    if (!user) return
    const next = await fetchMembership(user.id)
    setMembership(next)
    setLoading(false)
  }, [user])

  useEffect(() => {
    if (!user) return
    let active = true
    const apply = (next: Membership | null) => {
      if (!active) return
      setMembership(next)
      setLoading(false)
    }
    fetchMembership(user.id).then(apply)
    const channel = supabase
      .channel(`membership-${user.id}`)
      .on(
        'postgres_changes',
        { event: '*', schema: 'public', table: 'pharmacy_members', filter: `user_id=eq.${user.id}` },
        () => void fetchMembership(user.id).then(apply),
      )
      .subscribe()
    return () => {
      active = false
      void supabase.removeChannel(channel)
    }
  }, [user])

  const pending = membership?.status === 'pending'
  useEffect(() => {
    if (!pending) return
    const timer = window.setInterval(() => void refresh(), POLL_MS)
    return () => window.clearInterval(timer)
  }, [pending, refresh])

  return { membership, loading, refresh }
}
