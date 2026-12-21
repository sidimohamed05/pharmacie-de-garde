import { useEffect, useState } from 'react'
import { BookOpenCheck, CircleAlert, CreditCard, LoaderCircle, LogOut, PackageSearch, RefreshCw, ShieldX, Store, Wallet } from 'lucide-react'
import { Link, Outlet, useLocation, useNavigate } from 'react-router'
import logoMark from '../assets/logo-mark.svg'
import { Button } from '../components/Form'
import { isAdmin, signOut } from '../data'
import { useI18n } from '../i18n/context'
import { SalesPartitionsAlert } from './SalesPartitionsAlert'

const item = 'flex h-12 items-center gap-3 rounded-[14px] px-3 text-[15px] focus-visible:outline-2 focus-visible:outline-lime'
const idle = 'font-medium text-on-navy-muted hover:bg-white/8 hover:text-white'

const PAGES = [
  { to: '/admin/registry', icon: BookOpenCheck, key: 'registry' },
  { to: '/admin/medicines', icon: PackageSearch, key: 'medicines' },
  { to: '/admin/subscriptions', icon: CreditCard, key: 'subscriptions' },
  { to: '/admin/payments', icon: Wallet, key: 'payments' },
] as const

/** Phone: the same pages, as tabs above the page. */
function PhoneTabs() {
  const { t } = useI18n()
  const { pathname } = useLocation()
  return (
    // Four pages do not fit a phone without cutting their names: the row scrolls sideways instead.
    <nav aria-label={t.admin.title} className="flex gap-2 overflow-x-auto bg-navy px-4 pt-3 text-white [scrollbar-width:none] lg:hidden">
      {PAGES.map(({ to, icon: Icon, key }) => (
        <Link
          key={to}
          to={to}
          aria-current={pathname === to ? 'page' : undefined}
          ref={pathname === to ? (el) => el?.scrollIntoView({ block: 'nearest', inline: 'nearest' }) : undefined}
          className={`flex h-11 flex-none items-center justify-center gap-2 rounded-control px-3 text-[13px] whitespace-nowrap focus-visible:outline-2 focus-visible:outline-lime ${pathname === to ? 'bg-lime font-bold text-navy' : 'bg-white/8 font-medium text-on-navy-muted'}`}
        >
          <Icon size={18} aria-hidden="true" className="shrink-0" />
          <span>{t.admin[key].title}</span>
        </Link>
      ))}
    </nav>
  )
}

/** Computer: same navy column as the pharmacist side. On a phone, the page header has a back arrow. */
function Sidebar() {
  const { t } = useI18n()
  const { pathname } = useLocation()
  const navigate = useNavigate()
  return (
    <aside className="sticky top-0 hidden h-dvh w-64 shrink-0 flex-col bg-navy p-4 text-white lg:flex">
      <div className="flex items-center gap-3 px-2 pt-2">
        <span className="flex size-11 items-center justify-center rounded-[14px] bg-white">
          <img src={logoMark} alt="" className="h-8 w-7" />
        </span>
        <div className="min-w-0">
          <p className="font-display text-lg leading-tight font-extrabold">{t.appName}</p>
          <p className="text-xs text-on-navy-muted">{t.admin.title}</p>
        </div>
      </div>
      <nav aria-label={t.admin.title} className="mt-8 flex flex-1 flex-col gap-1">
        {PAGES.map(({ to, icon: Icon, key }) => (
          <Link key={to} to={to} aria-current={pathname === to ? 'page' : undefined} className={`${item} ${pathname === to ? 'bg-lime font-bold text-navy' : idle}`}>
            <Icon size={20} aria-hidden="true" />
            {t.admin[key].title}
          </Link>
        ))}
      </nav>
      <Link to="/pro" className={`${item} ${idle}`}>
        <Store size={20} aria-hidden="true" />
        {t.admin.toPharmacy}
      </Link>
      <button
        type="button"
        onClick={async () => {
          await signOut()
          navigate('/login', { replace: true })
        }}
        className={`${item} ${idle}`}
      >
        <LogOut size={20} aria-hidden="true" />
        {t.pro.signOut}
      </button>
    </aside>
  )
}

/** Supervisor pages: shown to supervisors only. The server checks again on every call. */
export default function AdminShell() {
  const { t } = useI18n()
  const [access, setAccess] = useState<'checking' | 'yes' | 'no' | 'error'>('checking')
  const [attempt, setAttempt] = useState(0)

  useEffect(() => {
    let active = true
    isAdmin()
      .then((yes) => active && setAccess(yes ? 'yes' : 'no'))
      .catch(() => active && setAccess('error')) // logged by the data layer
    return () => {
      active = false
    }
  }, [attempt])

  if (access === 'yes') {
    return (
      <div className="pro-v2 min-h-dvh bg-mist font-ui text-navy lg:flex">
        <Sidebar />
        <div className="min-w-0 flex-1 pb-12">
          <PhoneTabs />
          <SalesPartitionsAlert />
          <Outlet />
        </div>
      </div>
    )
  }
  return (
    <main className="pro-v2 flex min-h-dvh flex-col items-center justify-center gap-4 bg-mist p-6 text-center font-ui text-navy">
      {access === 'checking' ? (
        <p role="status" className="inline-flex items-center gap-2 text-slate">
          <LoaderCircle size={18} aria-hidden="true" className="motion-safe:animate-spin" />
          {t.common.loading}
        </p>
      ) : access === 'no' ? (
        <>
          <ShieldX size={40} aria-hidden="true" className="text-slate" />
          <h1 className="text-xl">{t.admin.refusedTitle}</h1>
          <p className="max-w-md text-slate">{t.admin.refused}</p>
          <Link to="/pro" className="inline-flex h-11 items-center rounded-control bg-navy px-4 font-medium text-white">
            {t.admin.toPharmacy}
          </Link>
        </>
      ) : (
        <>
          <CircleAlert size={40} aria-hidden="true" className="text-danger" />
          <p role="alert">{t.pro.errors.network}</p>
          <Button
            type="button"
            onClick={() => {
              setAccess('checking')
              setAttempt((n) => n + 1)
            }}
          >
            <RefreshCw size={18} aria-hidden="true" />
            {t.admin.retry}
          </Button>
        </>
      )}
    </main>
  )
}
