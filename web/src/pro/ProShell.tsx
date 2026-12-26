import { useEffect, type ReactNode } from 'react'
import {
  BellRing,
  CalendarCheck,
  ClipboardList,
  Home as HomeIcon,
  LogOut,
  Package,
  ScanBarcode,
  ScanFace,
  BarChart3,
  Receipt,
  Settings,
  ShieldAlert,
  ShieldCheck,
  Smartphone,
  ShoppingCart,
  Truck,
  Users, Wallet,
  ArrowLeftRight,
  UsersRound,
  X,
  type LucideIcon,
} from 'lucide-react'
import { Link, Outlet, useLocation, useNavigate } from 'react-router'
import logoMark from '../assets/logo-mark.svg'
import { DateText, Num, TimeOfDay } from '../components/Numbers'
import { Plural, Template } from '../components/Template'
import { BottomNav } from '../components/ui/BottomNav'
import { useAuth } from '../auth/context'
import { OwnershipOffers } from './OwnershipPanel'
import { signOut, isManagerRole } from '../data'
import { useI18n } from '../i18n/context'
import { setMode } from '../lib/mode'
import { PushPrompt } from '../components/PushPrompt'
import { useAccountKind } from '../auth/useAccountKind'
import { useIsAdmin } from './adminFlag'
import { ViewerShell } from './ViewerShell'
import { usePharmacyViewerLinks } from './viewerLinks'
import { useNewFaceDevices } from './faceDevice'
import { AccessGate } from './AccessGate'
import { PharmacySwitcher } from './PharmacySwitcher'
import { useMayCredit } from './parties/useMayCredit'
import { MembershipContext, useMembershipState, type Membership } from './membership'
import { useReservationRequests } from './requests'
import { RequestsContext, useRequests } from './shell'

type NavKey = 'home' | 'requests' | 'clock' | 'sell' | 'stock' | 'stats' | 'transactions' | 'till' | 'money' | 'purchases' | 'suppliers' | 'customers' | 'team' | 'attendance' | 'settings'
type NavDef = { key: NavKey; to: string; icon: LucideIcon; ownerOnly?: boolean; hideForViewer?: boolean }

const NAV: NavDef[] = [
  { key: 'home', to: '/pro', icon: HomeIcon },
  { key: 'requests', to: '/pro/requests', icon: CalendarCheck, hideForViewer: true },
  { key: 'clock', to: '/pro/clock', icon: ScanFace, hideForViewer: true },
  { key: 'sell', to: '/pro/sell', icon: ScanBarcode, hideForViewer: true },
  { key: 'stock', to: '/pro/stock', icon: Package },
  { key: 'stats', to: '/pro/stats', icon: BarChart3, ownerOnly: true },
  { key: 'transactions', to: '/pro/transactions', icon: Receipt },
  { key: 'till', to: '/pro/cash', icon: Wallet },
  { key: 'money', to: '/pro/money', icon: ArrowLeftRight, ownerOnly: true },
  { key: 'purchases', to: '/pro/purchases', icon: ShoppingCart },
  { key: 'suppliers', to: '/pro/suppliers', icon: Truck },
  { key: 'customers', to: '/pro/customers', icon: UsersRound },
  { key: 'team', to: '/pro/team', icon: Users, ownerOnly: true },
  { key: 'attendance', to: '/pro/attendance', icon: ClipboardList, ownerOnly: true },
  { key: 'settings', to: '/pro/settings', icon: Settings },
]

function currentKey(pathname: string): NavKey | undefined {
  if (pathname === '/pro') return 'home'
  if (pathname.startsWith('/pro/face') || pathname.startsWith('/pro/subscription')) return 'settings'
  return NAV.find((n) => n.key !== 'home' && pathname.startsWith(n.to))?.key
}

/** Desktop: navy column with every section (the pharmacist often works on a computer). */
function Sidebar({ membership }: { membership: Membership }) {
  const { t } = useI18n()
  const { pathname } = useLocation()
  const navigate = useNavigate()
  const { pendingCount } = useRequests()
  const current = currentKey(pathname)
  const viewer = membership.role === 'viewer'
  const vlinks = usePharmacyViewerLinks(membership.pharmacy_id, isManagerRole(membership.role)).links
  const viewerRequests = vlinks.filter((l) => l.direction === 'incoming').length
  const credit = useMayCredit(membership.pharmacy_id, membership.role === 'worker')
  const items = NAV.filter(
    (n) => (!n.ownerOnly || isManagerRole(membership.role) || viewer) && !(viewer && n.hideForViewer) && (n.key !== 'customers' || membership.role !== 'worker' || credit),
  )
  const admin = useIsAdmin()

  return (
    <aside className="sticky top-0 hidden h-dvh w-64 shrink-0 flex-col overflow-y-auto bg-navy p-4 text-white lg:flex">
      <div className="flex items-center gap-3 px-2 pt-2">
        <span className="flex size-11 items-center justify-center rounded-[14px] bg-white">
          <img src={logoMark} alt="" className="h-8 w-7" />
        </span>
        <div className="min-w-0">
          <p className="font-display text-lg leading-tight font-extrabold">{t.appName}</p>
          <p className="truncate text-xs text-on-navy-muted">
            <bdi>{membership.pharmacy.name}</bdi>
          </p>
        </div>
      </div>
      <PharmacySwitcher dark className="mt-4 px-2" />
      {viewer && <p className="mt-3 rounded-control bg-white/10 px-3 py-2 text-xs font-bold text-lime">{t.multi.viewerBadge}</p>}
      <nav aria-label={t.proNav.label} className="mt-6 flex flex-1 flex-col gap-1">
        {items.map(({ key, to, icon: Icon }) => {
          const active = key === current
          return (
            <Link
              key={key}
              to={to}
              aria-current={active ? 'page' : undefined}
              className={`flex h-12 items-center gap-3 rounded-[14px] px-3 text-[15px] focus-visible:outline-2 focus-visible:outline-lime ${
                active ? 'bg-lime font-bold text-navy' : 'font-medium text-on-navy-muted hover:bg-white/8 hover:text-white'
              }`}
            >
              <Icon size={20} strokeWidth={2} aria-hidden="true" />
              <span className="flex-1">{t.proNav[key]}</span>
              {key === 'team' && viewerRequests > 0 && (
                <span className={`min-w-6 rounded-full px-1.5 text-center text-xs leading-6 font-extrabold ${active ? 'bg-navy text-lime' : 'bg-lime text-navy'}`}>
                  <Num value={viewerRequests} />
                </span>
              )}
              {key === 'requests' && pendingCount > 0 && (
                <span className={`min-w-6 rounded-full px-1.5 text-center text-xs leading-6 font-extrabold ${active ? 'bg-navy text-lime' : 'bg-lime text-navy'}`}>
                  <Num value={pendingCount} />
                </span>
              )}
            </Link>
          )
        })}
      </nav>
      <Link
        to="/"
        onClick={() => setMode('citizen')}
        className="mb-1 flex h-12 items-center gap-3 rounded-[14px] px-3 text-[15px] font-medium text-on-navy-muted hover:bg-white/8 hover:text-white focus-visible:outline-2 focus-visible:outline-lime"
      >
        <Smartphone size={20} aria-hidden="true" />
        {t.proNav.citizenView}
      </Link>
      {admin && (
        <Link
          to="/admin"
          className="mb-1 flex h-12 items-center gap-3 rounded-[14px] border border-white/15 px-3 text-[15px] font-semibold text-white hover:bg-white/8 focus-visible:outline-2 focus-visible:outline-lime"
        >
          <ShieldCheck size={20} aria-hidden="true" />
          {t.admin.title}
        </Link>
      )}
      <button
        type="button"
        onClick={async () => {
          await signOut()
          navigate('/login', { replace: true })
        }}
        className="flex h-12 items-center gap-3 rounded-[14px] px-3 text-[15px] font-medium text-on-navy-muted hover:bg-white/8 hover:text-white focus-visible:outline-2 focus-visible:outline-lime"
      >
        <LogOut size={20} aria-hidden="true" />
        {t.pro.signOut}
      </button>
    </aside>
  )
}

/** Phone: floating navy bar, face clock-in in the middle (design/mockups/ProHome.dc.html). */
function MobileNav({ membership }: { membership: Membership }) {
  const { t } = useI18n()
  const { pathname } = useLocation()
  const { pendingCount } = useRequests()
  const current = currentKey(pathname)
  const owner = isManagerRole(membership.role)
  const viewer = membership.role === 'viewer'
  return (
    <div className="lg:hidden">
      <BottomNav
        label={t.proNav.label}
        current={current}
        items={[
          { key: 'home', label: t.proNav.home, icon: HomeIcon, to: '/pro' },
          // A viewer never sees citizens' requests (042): the stats screen takes their place.
          viewer
            ? { key: 'transactions', label: t.proNav.transactions, icon: Receipt, to: '/pro/transactions' }
            : {
                key: 'requests',
                label: t.proNav.requests,
                icon: CalendarCheck,
                to: '/pro/requests',
                badge: pendingCount,
                badgeLabel: t.proHome.waitingLabel.replace('{n}', String(pendingCount)),
              },
          { key: 'stock', label: t.proNav.stock, icon: Package, to: '/pro/stock' },
          owner || viewer
            ? { key: 'team', label: t.proNav.team, icon: Users, to: '/pro/team' }
            : { key: 'settings', label: t.proNav.account, icon: Settings, to: '/pro/settings' },
        ]}
        action={viewer ? { label: t.proNav.attendance, icon: ClipboardList, to: '/pro/attendance' } : { label: t.proNav.clock, icon: ScanFace, to: '/pro/clock' }}
      />
    </div>
  )
}

/** Android app: ask gently, once signed in, to be told of new reservations (032). */
function ProPushPrompt() {
  const { t } = useI18n()
  return <PushPrompt text={t.push.proText} className="mx-4 mt-4 lg:mx-8" />
}

/** Phone: back to the citizen screens (the choice is remembered for the next launch). */
function MobileCitizenLink() {
  const { t } = useI18n()
  return (
    <Link
      to="/"
      onClick={() => setMode('citizen')}
      className="flex h-10 items-center justify-center gap-2 bg-white text-sm font-semibold text-teal-dark focus-visible:outline-2 focus-visible:-outline-offset-2 focus-visible:outline-teal lg:hidden"
    >
      <Smartphone size={16} aria-hidden="true" />
      {t.proNav.citizenView}
    </Link>
  )
}

/** Phone, supervisors only: the bottom bar is full, so the way to /admin is a slim strip above the page. */
function MobileAdminLink() {
  const { t } = useI18n()
  const admin = useIsAdmin()
  if (!admin) return null
  return (
    <Link
      to="/admin"
      className="flex h-10 items-center justify-center gap-2 bg-navy text-sm font-semibold text-lime focus-visible:outline-2 focus-visible:-outline-offset-2 focus-visible:outline-lime lg:hidden"
    >
      <ShieldCheck size={16} aria-hidden="true" />
      {t.admin.title}
    </Link>
  )
}

/** A request arrived while the pharmacist is on another page: lime banner (the sound already rang). */
function RequestToast() {
  const { t } = useI18n()
  const { pathname } = useLocation()
  const { alert, dismissAlert, pendingCount } = useRequests()
  if (!alert || pathname === '/pro' || pathname === '/pro/requests') return null
  return (
    <div role="alert" className="sticky top-0 z-40 px-4 pt-3 lg:px-8">
      <div className="mx-auto flex max-w-5xl items-center gap-3 rounded-[20px] bg-lime p-3 text-navy shadow-float">
        <BellRing size={22} aria-hidden="true" className="shrink-0 motion-safe:animate-bounce" />
        <div className="min-w-0 flex-1 text-sm">
          <p className="font-bold">{t.requests.newAlert}</p>
          <p className="truncate">
            <Template text={t.requests.newAlertText} values={{ name: <bdi>{alert.customer_name}</bdi>, medicine: <bdi dir="ltr">{alert.medicine.name}</bdi> }} />
            {pendingCount > 1 && (
              <>
                {' · '}
                <Plural n={pendingCount} forms={t.proHome.waiting} />
              </>
            )}
          </p>
        </div>
        <Link
          to="/pro/requests"
          onClick={dismissAlert}
          className="inline-flex h-11 shrink-0 items-center rounded-control bg-navy px-3.5 text-sm font-bold text-white focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-navy"
        >
          {t.requests.view}
        </Link>
        <button
          type="button"
          onClick={dismissAlert}
          aria-label={t.requests.dismiss}
          title={t.requests.dismiss}
          className="flex size-11 shrink-0 items-center justify-center rounded-control hover:bg-navy/10"
        >
          <X size={18} aria-hidden="true" />
        </button>
      </div>
    </div>
  )
}

/** Someone enrolled a face on this account from another device: the owner of the account must know. */
function FaceDeviceAlert() {
  const { t } = useI18n()
  const { user } = useAuth()
  const { pathname } = useLocation()
  const { devices, dismiss } = useNewFaceDevices(user?.id)
  if (devices.length === 0 || pathname.startsWith('/pro/face')) return null
  const texts = t.presence.devices
  return (
    <div role="alert" className="px-4 py-3 lg:px-8">
      <div className="mx-auto flex max-w-5xl flex-col gap-3 rounded-[20px] bg-warn-soft p-4 text-navy">
        <div className="flex items-start gap-3">
          <ShieldAlert size={22} aria-hidden="true" className="mt-0.5 shrink-0 text-warn-ink" />
          <div className="min-w-0 flex-1 text-sm">
            <p className="font-bold">{texts.alertTitle}</p>
            {devices.map((d) => (
              <p key={`${d.device_id}${d.enrolled_at}`}>
                {d.kind ? texts[d.kind] : texts.old}
                {' · '}
                <Template
                  text={texts.enrolledAt}
                  values={{ date: <DateText day={d.enrolled_at.slice(0, 10)} />, time: <TimeOfDay iso={d.enrolled_at} /> }}
                />
              </p>
            ))}
            <p className="mt-1">{texts.alertHelp}</p>
          </div>
        </div>
        <div className="flex flex-wrap gap-2">
          <Link
            to="/pro/face"
            className="inline-flex h-11 items-center rounded-control bg-navy px-4 text-sm font-bold text-white focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-navy"
          >
            {texts.alertReview}
          </Link>
          <button
            type="button"
            onClick={dismiss}
            className="inline-flex h-11 items-center rounded-control border border-navy/30 px-4 text-sm font-bold hover:bg-navy/10"
          >
            {texts.alertMine}
          </button>
        </div>
      </div>
    </div>
  )
}

function ActiveShell({ membership, children }: { membership: Membership; children: ReactNode }) {
  const { t } = useI18n()
  const requests = useReservationRequests(membership.role === 'viewer' ? null : membership.pharmacy_id)
  return (
    <RequestsContext.Provider value={requests}>
      <div className="lg:flex">
        <Sidebar membership={membership} />
        <div className="pb-bottom-nav min-w-0 flex-1 lg:pb-12">
          <MobileCitizenLink />
          <MobileAdminLink />
          <div className="px-4 pt-3 lg:hidden">
            <PharmacySwitcher />
            {membership.role === 'viewer' && <p className="rounded-control bg-navy px-3 py-2 text-sm font-bold text-lime">{t.multi.viewerBadge}</p>}
          </div>
          <RequestToast />
          <OwnershipOffers />
          <FaceDeviceAlert />
          <ProPushPrompt />
          <AccessGate membership={membership}>{children}</AccessGate>
        </div>
      </div>
      <MobileNav membership={membership} />
    </RequestsContext.Provider>
  )
}

/**
 * Every /pro page: v2 look (`pro-v2` maps the older panels onto the v2 colors and shapes),
 * the membership (loaded once), and for an active member the navigation + request alerts.
 */
function PharmacistShell() {
  const state = useMembershipState()
  const active = state.membership?.status === 'active' ? state.membership : null
  // An active member who is on the pharmacist side: the app reopens here (LaunchRedirect).
  const isActive = active !== null
  useEffect(() => {
    if (isActive) setMode('pro')
  }, [isActive])
  return (
    <MembershipContext.Provider value={state}>
      <div className="pro-v2 min-h-dvh bg-mist font-ui text-navy">
        {active ? (
          <ActiveShell membership={active}>
            <Outlet />
          </ActiveShell>
        ) : (
          <Outlet />
        )}
      </div>
    </MembershipContext.Provider>
  )
}

/** Every /pro page: a viewer account has its own interface (044); a pharmacist keeps the one above. */
export function ProShell() {
  const { kind, loading } = useAccountKind()
  if (loading || kind === null) return <div className="min-h-dvh bg-mist" aria-busy="true" />
  return kind === 'viewer' ? <ViewerShell /> : <PharmacistShell />
}
