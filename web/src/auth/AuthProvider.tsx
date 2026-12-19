import { useEffect, useMemo, useState, type ReactNode } from 'react'
import { getAuthSession, onAuthChange, type AuthSession } from '../data'
import { supabaseConfigError } from '../lib/supabase'
import { AuthContext } from './context'

/** supabase-js clears the tokens from an email link but leaves a bare "#" (e.g. /pro#). */
function removeEmptyHash() {
  if (window.location.href.endsWith('#')) {
    window.history.replaceState(window.history.state, '', window.location.pathname + window.location.search)
  }
}

export function AuthProvider({ children }: { children: ReactNode }) {
  const [session, setSession] = useState<AuthSession | null>(null)
  const [loading, setLoading] = useState(!supabaseConfigError)

  useEffect(() => {
    if (supabaseConfigError) return
    // getSession() waits for the client to read tokens from an email link in the URL.
    void getAuthSession().then((current) => {
      removeEmptyHash()
      setSession(current)
      setLoading(false)
    })
    // Keep this callback synchronous: calling Supabase inside it can deadlock.
    return onAuthChange(setSession)
  }, [])

  // A citizen who reserved has an anonymous session (same storage). It is not a pharmacist
  // account: the pharmacist screens and the login pages see "no session".
  const accountSession = session?.user.is_anonymous ? null : session
  const value = useMemo(() => ({ session: accountSession, user: accountSession?.user ?? null, loading }), [accountSession, loading])
  return <AuthContext.Provider value={value}>{children}</AuthContext.Provider>
}
