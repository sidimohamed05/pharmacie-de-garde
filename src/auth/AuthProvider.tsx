import type { Session } from '@supabase/supabase-js'
import { useEffect, useMemo, useState, type ReactNode } from 'react'
import { supabase, supabaseConfigError } from '../lib/supabase'
import { AuthContext } from './context'

/** supabase-js clears the tokens from an email link but leaves a bare "#" (e.g. /pro#). */
function removeEmptyHash() {
  if (window.location.href.endsWith('#')) {
    window.history.replaceState(window.history.state, '', window.location.pathname + window.location.search)
  }
}

export function AuthProvider({ children }: { children: ReactNode }) {
  const [session, setSession] = useState<Session | null>(null)
  const [loading, setLoading] = useState(!supabaseConfigError)

  useEffect(() => {
    if (supabaseConfigError) return
    // getSession() waits for the client to read tokens from an email link in the URL.
    supabase.auth.getSession().then(({ data }) => {
      removeEmptyHash()
      setSession(data.session)
      setLoading(false)
    })
    // Keep this callback synchronous: calling Supabase inside it can deadlock.
    const { data } = supabase.auth.onAuthStateChange((_event, next) => setSession(next))
    return () => data.subscription.unsubscribe()
  }, [])

  const value = useMemo(() => ({ session, user: session?.user ?? null, loading }), [session, loading])
  return <AuthContext.Provider value={value}>{children}</AuthContext.Provider>
}
