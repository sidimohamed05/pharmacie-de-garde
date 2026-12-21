import { LoaderCircle } from 'lucide-react'
import { Navigate, Outlet, useLocation } from 'react-router'
import { useI18n } from '../i18n/context'
import { useAuth } from './context'

/** Guards child routes: visitors without a session go to /login, then come back (query kept: ?code= of an invitation). */
export function RequireAuth() {
  const { t } = useI18n()
  const { session, loading } = useAuth()
  const location = useLocation()

  if (loading) {
    return (
      <p className="mx-auto flex max-w-3xl items-center gap-2 px-4 py-8 text-slate">
        <LoaderCircle size={18} aria-hidden="true" className="motion-safe:animate-spin" />
        {t.common.loading}
      </p>
    )
  }
  if (!session) return <Navigate to="/login" replace state={{ from: location.pathname + location.search }} />
  return <Outlet />
}
