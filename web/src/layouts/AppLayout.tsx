import { Outlet, useLocation } from 'react-router'
import { configError } from '../data'
import { ConfigError } from '../pages/ConfigError'

/** Every screen draws its own header; this only stops the app when Supabase is not configured. */
export function AppLayout() {
  const { pathname } = useLocation()
  if (configError && !pathname.startsWith('/dev/')) return <ConfigError message={configError} />
  return <Outlet />
}
