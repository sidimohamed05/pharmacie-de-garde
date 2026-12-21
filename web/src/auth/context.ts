import type { AuthSession } from '../data'
import { publicUrl } from '../lib/native'
import { createContext, useContext } from 'react'

export type AuthValue = {
  session: AuthSession | null
  user: AuthSession['user'] | null
  /** True until the initial session (including tokens in an email link) is known. */
  loading: boolean
}

export const AuthContext = createContext<AuthValue | null>(null)

export function useAuth(): AuthValue {
  const value = useContext(AuthContext)
  if (!value) throw new Error('useAuth must be used inside <AuthProvider>')
  return value
}

/**
 * Where Supabase email links come back to: the current site locally and on Vercel; the public site
 * from the Android app (a link to the app's https://localhost would open nothing).
 */
export function redirectUrl(path: string): string {
  return publicUrl(path)
}
