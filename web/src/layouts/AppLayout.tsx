import { Outlet, useLocation } from 'react-router'
import { OfflineBanner } from '../citizen/OfflineBanner'
import { UpdateBar } from '../components/UpdateBar'
import { configError } from '../data'
import { ConfigError } from '../pages/ConfigError'
import { LaunchRedirect } from './LaunchRedirect'

/** Citizen screens: the only ones that work without a connection (saved copy, v2.19). */
const CITIZEN_PATHS = /^\/($|map|m\/|p\/|r($|\/)|account)/

/** Every screen draws its own header; this only stops the app when Supabase is not configured. */
export function AppLayout() {
  const { pathname } = useLocation()
  if (configError && !pathname.startsWith('/dev/')) return <ConfigError message={configError} />
  return (
    <LaunchRedirect>
      {CITIZEN_PATHS.test(pathname) && <OfflineBanner />}
      <Outlet />
      <UpdateBar />
    </LaunchRedirect>
  )
}
