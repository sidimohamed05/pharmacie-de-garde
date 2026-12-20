import { Outlet, useLocation } from 'react-router'
import { supabaseConfigError } from '../lib/supabase'
import { ConfigError } from '../pages/ConfigError'

/** Every screen draws its own header; this only stops the app when Supabase is not configured. */
export function AppLayout() {
  const { pathname } = useLocation()
  if (supabaseConfigError && !pathname.startsWith('/dev/')) return <ConfigError message={supabaseConfigError} />
  return <Outlet />
}
