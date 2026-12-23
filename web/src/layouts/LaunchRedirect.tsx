import { useEffect, useState, type ReactNode } from 'react'
import { useNavigate } from 'react-router'
import { useAuth } from '../auth/context'
import { getAdminStatus, getMyMembership } from '../data'
import { getMode, isInstalledApp, setMode } from '../lib/mode'

const GIVE_UP_MS = 3000

// Decided once per launch of the app (a module lives as long as the page): later visits to « / » are free.
let decided = false
const startedOnHome = window.location.pathname === '/'
const wantsPro = () => startedOnHome && isInstalledApp() && getMode() === 'pro'

/**
 * Cold start of the installed app on « / » with « pharmacist » as last mode: if the person is signed in
 * and an active member of a pharmacy, go to /pro. In every other case (no session, removed from the
 * team, offline, opened on another page such as a notification link) nothing changes.
 * While the answer is awaited nothing is drawn, so the citizen home does not flash.
 */
export function LaunchRedirect({ children }: { children: ReactNode }) {
  const { user, loading } = useAuth()
  const navigate = useNavigate()
  const [waiting, setWaiting] = useState(() => !decided && wantsPro())

  useEffect(() => {
    if (!waiting || loading) return
    decided = true
    let active = true
    const done = (target: string | null) => {
      if (!active) return
      // A notification tap may already have opened another page: never override it.
      if (target && window.location.pathname === '/') void navigate(target, { replace: true })
      setWaiting(false)
    }
    if (!user) {
      done(null)
      return
    }
    const timer = window.setTimeout(() => done(null), GIVE_UP_MS)
    getMyMembership(user.id)
      .then((m) => {
        if (m?.status === 'active') return done('/pro')
        // A supervisor has no pharmacy: the app opens on the supervisor space.
        return getAdminStatus().then((a) => {
          if (a.is_admin && !m) return done('/admin')
          setMode('citizen') // removed from the team: back to the citizen side for good
          done(null)
        })
      })
      .catch(() => done(null))
      .finally(() => window.clearTimeout(timer))
    return () => {
      active = false
      window.clearTimeout(timer)
    }
  }, [waiting, loading, user, navigate])

  return waiting ? null : children
}
