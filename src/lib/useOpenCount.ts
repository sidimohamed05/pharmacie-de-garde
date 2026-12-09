import { useEffect, useState } from 'react'
import { supabase, supabaseConfigError } from './supabase'

/** Number of pharmacies open right now, kept live through Realtime on pharmacy_status. */
export function useOpenCount(): number | null {
  const [count, setCount] = useState<number | null>(null)

  useEffect(() => {
    if (supabaseConfigError) return
    let active = true
    const refresh = async () => {
      const { count: n, error } = await supabase
        .from('pharmacy_status')
        .select('pharmacy_id', { count: 'exact', head: true })
        .eq('is_open', true)
      if (!active) return
      if (error) console.error('[open-count]', error)
      else setCount(n ?? 0)
    }
    void refresh()
    const channel = supabase
      .channel('open-count')
      .on('postgres_changes', { event: '*', schema: 'public', table: 'pharmacy_status' }, () => void refresh())
      .subscribe()
    return () => {
      active = false
      void supabase.removeChannel(channel)
    }
  }, [])

  return count
}
