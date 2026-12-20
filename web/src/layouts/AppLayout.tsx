import { Link, Outlet, useLocation } from 'react-router'
import { LanguageSwitcher } from '../components/LanguageSwitcher'
import { Logo } from '../components/Logo'
import { useI18n } from '../i18n/context'
import { getRole } from '../lib/role'
import { supabaseConfigError } from '../lib/supabase'
import { ConfigError } from '../pages/ConfigError'

export function AppLayout() {
  const { t } = useI18n()
  const { pathname } = useLocation()
  const isDev = pathname.startsWith('/dev/')
  // v2 screens draw their own header.
  const v2Screen =
    pathname === '/citizen' ||
    pathname === '/map' ||
    pathname.startsWith('/m/') ||
    pathname.startsWith('/p/') ||
    pathname === '/r' ||
    pathname.startsWith('/r/') ||
    pathname === '/pro' ||
    pathname.startsWith('/pro/') ||
    ['/login', '/signup', '/check-email', '/forgot-password', '/reset-password'].includes(pathname)
  const showChangeRole = getRole() !== null && pathname !== '/' && pathname !== '/welcome' && !isDev

  return (
    <div className="flex min-h-dvh flex-col">
      {!v2Screen && (
        <header className="border-b border-line bg-surface">
          <div className="mx-auto flex h-14 max-w-3xl items-center justify-between gap-3 px-4">
            <Link to="/" className="inline-flex items-center gap-2 text-lg font-semibold text-primary">
              <Logo size={28} />
              {t.appName}
            </Link>
            <div className="flex items-center gap-4">
              {showChangeRole && (
                <Link to="/welcome" className="text-sm text-primary underline underline-offset-2">
                  {t.nav.changeRole}
                </Link>
              )}
              <LanguageSwitcher />
            </div>
          </div>
        </header>
      )}
      <div className="flex-1">
        {supabaseConfigError && !isDev ? <ConfigError message={supabaseConfigError} /> : <Outlet />}
      </div>
    </div>
  )
}
