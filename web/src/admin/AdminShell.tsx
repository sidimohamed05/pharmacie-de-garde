import { useEffect, useState, type ReactNode } from 'react'
import { BookOpenCheck, CircleAlert, LayoutDashboard, Store, Users, CreditCard, LoaderCircle, LogOut, PackageSearch, PackageX, RefreshCw, ScanBarcode, ScrollText, ShieldAlert, ShieldCheck, ShieldX, Wallet, Truck } from 'lucide-react'
import { Link, Outlet, useLocation, useNavigate } from 'react-router'
import logoMark from '../assets/logo-mark.svg'
import { Button } from '../components/Form'
import { useAuth } from '../auth/context'
import { getAdminStatus, signOut, type AdminStatus } from '../data'
import { Template } from '../components/Template'
import { useI18n } from '../i18n/context'
import { setMode } from '../lib/mode'
import { AdminLogin, MfaChallenge } from './AdminGate'
import { SalesPartitionsAlert } from './SalesPartitionsAlert'

const item = 'flex h-12 shrink-0 items-center gap-3 rounded-[14px] px-3 text-[15px] focus-visible:outline-2 focus-visible:outline-lime'
const idle = 'font-medium text-on-navy-muted hover:bg-white/8 hover:text-white'

const PAGES = [
  { to: '/admin', icon: LayoutDashboard, key: 'dashboard' },
  { to: '/admin/pharmacies', icon: Store, key: 'pharmacies' },
  { to: '/admin/accounts', icon: Users, key: 'accounts' },
  { to: '/admin/registry', icon: BookOpenCheck, key: 'registry' },
  { to: '/admin/medicines', icon: PackageSearch, key: 'medicines' },
  { to: '/admin/barcodes', icon: ScanBarcode, key: 'barcodes' },
  { to: '/admin/unregistered', icon: PackageX, key: 'unregistered' },
  { to: '/admin/suppliers', icon: Truck, key: 'suppliers' },
  { to: '/admin/subscriptions', icon: CreditCard, key: 'subscriptions' },
  { to: '/admin/payments', icon: Wallet, key: 'payments' },
  { to: '/admin/audit', icon: ScrollText, key: 'audit' },
  { to: '/admin/security', icon: ShieldCheck, key: 'security' },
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
          <span>{key === 'dashboard' ? t.adminPh.dash : key === 'pharmacies' ? t.adminPh.title : key === 'accounts' ? t.viewer.admin.nav : key === 'barcodes' ? t.barcodes.admin.nav : key === 'unregistered' ? t.unreg.nav : key === 'suppliers' ? t.directory.nav : key === 'audit' ? t.adminPanel.audit : t.admin[key].title}</span>
        </Link>
      ))}
    </nav>
  )
}

function SignOutButton({ className }: { className: string }) {
  const { t } = useI18n()
  const navigate = useNavigate()
  return (
    <button
      type="button"
      onClick={async () => {
        await signOut()
        navigate('/admin', { replace: true })
      }}
      className={className}
    >
      <LogOut size={20} aria-hidden="true" />
      {t.adminPanel.signOut}
    </button>
  )
}

/** Computer: same navy column as the pharmacist side. On a phone, the page header has a back arrow. */
function Sidebar() {
  const { t } = useI18n()
  const { pathname } = useLocation()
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
      <nav aria-label={t.admin.title} className="mt-6 flex min-h-0 flex-1 flex-col gap-1 overflow-y-auto">
        {PAGES.map(({ to, icon: Icon, key }) => (
          <Link
            key={to}
            to={to}
            aria-current={pathname === to ? 'page' : undefined}
            ref={pathname === to ? (el) => el?.scrollIntoView({ block: 'nearest' }) : undefined}
            className={`${item} ${pathname === to ? 'bg-lime font-bold text-navy' : idle}`}>
            <Icon size={20} aria-hidden="true" />
            {key === 'dashboard' ? t.adminPh.dash : key === 'pharmacies' ? t.adminPh.title : key === 'accounts' ? t.viewer.admin.nav : key === 'barcodes' ? t.barcodes.admin.nav : key === 'unregistered' ? t.unreg.nav : key === 'suppliers' ? t.directory.nav : key === 'audit' ? t.adminPanel.audit : t.admin[key].title}
          </Link>
        ))}
      </nav>
      {/* Outside the scrolling list: always visible, however short the screen. */}
      <SignOutButton className={`${item} mt-2 border border-white/20 font-semibold text-white hover:bg-white/8`} />
    </aside>
  )
}

/** Banner on every page while the supervisor has not linked an authenticator app yet. */
function MfaBanner() {
  const { t } = useI18n()
  return (
    <Link to="/admin/security" className="flex items-center gap-2 bg-warn-soft px-4 py-3 text-sm font-semibold text-warn-ink">
      <ShieldAlert size={18} aria-hidden="true" className="shrink-0" />
      {t.admin.security.banner}
    </Link>
  )
}

/**
 * Supervisor pages (035): own sign-in when there is no session, second step (authenticator app) when
 * one is linked, then the pages. The server checks again on every call (private.assert_admin).
 */
export default function AdminShell() {
  const { t } = useI18n()
  const { session, loading } = useAuth()
  const navigate = useNavigate()
  const userId = session?.user.id ?? null
  const [loaded, setLoaded] = useState<{ userId: string; status: AdminStatus | null; failed: boolean } | null>(null)
  const [attempt, setAttempt] = useState(0)

  useEffect(() => {
    if (!userId) return
    let active = true
    getAdminStatus()
      .then((status) => active && setLoaded({ userId, status, failed: false }))
      .catch(() => active && setLoaded({ userId, status: null, failed: true })) // logged by the data layer
    return () => {
      active = false
    }
  }, [userId, attempt])

  // The installed app reopens on the supervisor space (LaunchRedirect), like a pharmacist's on /pro.
  const allowed = loaded?.status?.allowed === true
  useEffect(() => {
    if (allowed) setMode('pro')
  }, [allowed])

  const reload = () => {
    setLoaded(null)
    setAttempt((n) => n + 1)
  }
  // Same status read again without leaving the page (the two-step banner goes once the app is linked).
  const refreshStatus = () => setAttempt((n) => n + 1)
  const otherAccount = async () => {
    await signOut()
    setLoaded(null)
  }

  if (loading) return <Checking />
  if (!session) return <AdminLogin />
  if (!loaded || loaded.userId !== userId) return <Checking />
  const status = loaded.status
  if (loaded.failed || !status) {
    return (
      <Centered>
        <CircleAlert size={40} aria-hidden="true" className="text-danger" />
        <p role="alert">{t.pro.errors.network}</p>
        <Button type="button" onClick={reload}>
          <RefreshCw size={18} aria-hidden="true" />
          {t.admin.retry}
        </Button>
      </Centered>
    )
  }
  if (!status.is_admin) {
    return (
      <Centered>
        <ShieldX size={40} aria-hidden="true" className="text-slate" />
        <h1 className="text-xl">{t.admin.refusedTitle}</h1>
        <p className="max-w-md text-slate">
          <Template text={t.admin.gate.signedAs} values={{ email: <bdi>{session.user.email ?? ''}</bdi> }} />
        </p>
        <Button type="button" onClick={() => void otherAccount()}>
          <LogOut size={18} aria-hidden="true" />
          {t.admin.gate.otherAccount}
        </Button>
      </Centered>
    )
  }
  if (!status.allowed) return <MfaChallenge onDone={reload} onOtherAccount={() => void otherAccount().then(() => navigate('/admin', { replace: true }))} />

  return (
    <div className="pro-v2 min-h-dvh bg-mist font-ui text-navy lg:flex">
      <Sidebar />
      <div className="min-w-0 flex-1 pb-12">
        <PhoneTabs />
        {!status.mfa_enrolled && <MfaBanner />}
        <SalesPartitionsAlert />
        <Outlet context={refreshStatus} />
        {/* Phone: no side column, so it closes every page. */}
        <div className="mx-auto mt-8 w-full max-w-5xl px-4 lg:hidden">
          <SignOutButton className="flex h-12 w-full items-center justify-center gap-2 rounded-[14px] border border-edge bg-white text-[15px] font-semibold text-navy focus-visible:outline-2 focus-visible:outline-teal" />
        </div>
      </div>
    </div>
  )
}

function Centered({ children }: { children: ReactNode }) {
  return <main className="pro-v2 flex min-h-dvh flex-col items-center justify-center gap-4 bg-mist p-6 text-center font-ui text-navy">{children}</main>
}

function Checking() {
  const { t } = useI18n()
  return (
    <Centered>
      <p role="status" className="inline-flex items-center gap-2 text-slate">
        <LoaderCircle size={18} aria-hidden="true" className="motion-safe:animate-spin" />
        {t.common.loading}
      </p>
    </Centered>
  )
}
