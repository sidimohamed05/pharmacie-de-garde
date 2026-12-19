import { useEffect, useState } from 'react'
import { supabase, supabaseConfigError } from '../lib/supabase'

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

export type PharmacyStatus = { pharmacy_id: string; is_open: boolean; on_duty_today: boolean; updated_at: string }

export type Medicine = { id: string; name: string; dci: string | null; form: string | null }

// Public columns only (join_code is not readable by anyone, see 001).
export const PHARMACY_COLUMNS = 'id, name, quartier, address, phone, whatsapp, lat, lng, maps_url, is_demo'

/** "Doliprane · Comprimé 500 mg": how a medicine is named to a person. */
export function medicineLabel(m: Pick<Medicine, 'name' | 'form'>): string {
  return m.form ? `${m.name} · ${m.form}` : m.name
}

type Load<T> = { data: T; error: boolean }

/** All pharmacies and their live status (pharmacy_status is in Realtime). */
export function usePharmacies(): Load<{ pharmacies: Pharmacy[]; statuses: Map<string, PharmacyStatus> } | null> {
  const [pharmacies, setPharmacies] = useState<Pharmacy[] | null>(null)
  const [statuses, setStatuses] = useState<Map<string, PharmacyStatus>>(new Map())
  const [error, setError] = useState(false)

  useEffect(() => {
    if (supabaseConfigError) return
    let active = true
    Promise.all([
      supabase.from('pharmacies').select(PHARMACY_COLUMNS).order('name'),
      supabase.from('pharmacy_status').select('pharmacy_id, is_open, on_duty_today, updated_at'),
    ]).then(([ph, st]) => {
      if (!active) return
      if (ph.error || st.error) {
        console.error('[pharmacies]', ph.error ?? st.error)
        setError(true)
        return
      }
      setPharmacies(ph.data as Pharmacy[])
      setStatuses(new Map((st.data as PharmacyStatus[]).map((s) => [s.pharmacy_id, s])))
    })

    const channel = supabase
      .channel('citizen-status')
      .on('postgres_changes', { event: '*', schema: 'public', table: 'pharmacy_status' }, (payload) => {
        const row = payload.new as PharmacyStatus
        if (!row?.pharmacy_id) return
        setStatuses((prev) => new Map(prev).set(row.pharmacy_id, row))
      })
      .subscribe()
    return () => {
      active = false
      void supabase.removeChannel(channel)
    }
  }, [])

  return { data: pharmacies ? { pharmacies, statuses } : null, error }
}

/** Live status of one pharmacy. */
export function usePharmacyStatus(pharmacyId: string): PharmacyStatus | null {
  const [status, setStatus] = useState<PharmacyStatus | null>(null)
  useEffect(() => {
    if (supabaseConfigError) return
    let active = true
    supabase
      .from('pharmacy_status')
      .select('pharmacy_id, is_open, on_duty_today, updated_at')
      .eq('pharmacy_id', pharmacyId)
      .maybeSingle()
      .then(({ data, error }) => {
        if (error) console.error('[status]', error)
        if (active) setStatus((data as PharmacyStatus | null) ?? null)
      })
    const channel = supabase
      .channel(`status-${pharmacyId}`)
      .on(
        'postgres_changes',
        { event: '*', schema: 'public', table: 'pharmacy_status', filter: `pharmacy_id=eq.${pharmacyId}` },
        (payload) => {
          if (active && (payload.new as PharmacyStatus)?.pharmacy_id) setStatus(payload.new as PharmacyStatus)
        },
      )
      .subscribe()
    return () => {
      active = false
      void supabase.removeChannel(channel)
    }
  }, [pharmacyId])
  return status
}

/** Shared medicine catalog (public, small enough to search in the browser). */
export function useCatalog(): Medicine[] {
  const [catalog, setCatalog] = useState<Medicine[]>([])
  useEffect(() => {
    if (supabaseConfigError) return
    let active = true
    supabase
      .from('medicines')
      .select('id, name, dci, form')
      .order('name')
      .limit(5000)
      .then(({ data, error }) => {
        if (error) console.error('[catalog]', error)
        if (active) setCatalog((data as Medicine[] | null) ?? [])
      })
    return () => {
      active = false
    }
  }, [])
  return catalog
}

type AvailabilityRow = { pharmacy_id: string; medicine_id: string; in_stock: boolean }

/**
 * Which pharmacies have one medicine in stock (never the quantity), kept live.
 * Realtime cannot filter DELETE events, so deletions are listened to unfiltered and matched here.
 */
export function useAvailability(medicineId: string | null): Map<string, boolean> | null {
  const [result, setResult] = useState<{ id: string; map: Map<string, boolean> } | null>(null)

  useEffect(() => {
    if (!medicineId || supabaseConfigError) return
    let active = true
    const update = (fn: (prev: Map<string, boolean>) => Map<string, boolean>) =>
      setResult((prev) => (prev && prev.id === medicineId ? { id: medicineId, map: fn(prev.map) } : prev))

    supabase
      .from('availability')
      .select('pharmacy_id, medicine_id, in_stock')
      .eq('medicine_id', medicineId)
      .then(({ data, error }) => {
        if (error) console.error('[availability]', error)
        if (!active) return
        const rows = (data as AvailabilityRow[] | null) ?? []
        setResult({ id: medicineId, map: new Map(rows.map((r) => [r.pharmacy_id, r.in_stock])) })
      })

    const onUpsert = (payload: { new: unknown }) => {
      const row = payload.new as AvailabilityRow
      update((prev) => new Map(prev).set(row.pharmacy_id, row.in_stock))
    }
    const channel = supabase
      .channel(`availability-${medicineId}`)
      .on('postgres_changes', { event: 'INSERT', schema: 'public', table: 'availability', filter: `medicine_id=eq.${medicineId}` }, onUpsert)
      .on('postgres_changes', { event: 'UPDATE', schema: 'public', table: 'availability', filter: `medicine_id=eq.${medicineId}` }, onUpsert)
      .on('postgres_changes', { event: 'DELETE', schema: 'public', table: 'availability' }, (payload) => {
        const old = payload.old as Partial<AvailabilityRow>
        if (old.medicine_id !== medicineId || !old.pharmacy_id) return
        update((prev) => {
          const next = new Map(prev)
          next.delete(old.pharmacy_id!)
          return next
        })
      })
      .subscribe()
    return () => {
      active = false
      void supabase.removeChannel(channel)
    }
  }, [medicineId])

  return medicineId && result?.id === medicineId ? result.map : null
}

// ----------------------------------------------------------------------------- links

function digitsOnly(phone: string): string {
  return phone.replace(/\D/g, '')
}

/** wa.me link with a ready-made message. Numbers are stored as +222XXXXXXXX. */
export function whatsappUrl(number: string, message: string): string {
  return `https://wa.me/${digitsOnly(number)}?text=${encodeURIComponent(message)}`
}

export function telUrl(number: string): string {
  return `tel:+${digitsOnly(number)}`
}

/** Google Maps directions to the pharmacy (falls back to its saved Maps link). */
export function directionsUrl(p: Pick<Pharmacy, 'lat' | 'lng' | 'maps_url'>): string | null {
  if (p.lat != null && p.lng != null) return `https://www.google.com/maps/dir/?api=1&destination=${p.lat},${p.lng}`
  return p.maps_url
}
