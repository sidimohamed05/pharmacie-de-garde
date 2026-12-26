import { useEffect, type ReactNode } from 'react'
import {
  BarChart3,
  Building2,
  ClipboardList,
  Hourglass,
  LayoutGrid,
  Link2,
  LogOut,
  Package,
  Receipt,
  Settings,
  ShieldCheck,
  Smartphone,
  ShoppingCart,
  Truck,
  Users, Wallet,
  ArrowLeftRight,
  UsersRound,
  type LucideIcon,
} from 'lucide-react'
import { Link, Navigate, Outlet, useLocation, useNavigate } from 'react-router'
import logoMark from '../assets/logo-mark.svg'
import { PushPrompt } from '../components/PushPrompt'
import { BottomNav } from '../components/ui/BottomNav'
import { signOut } from '../data'
import { useI18n } from '../i18n/context'
import { setMode } from '../lib/mode'
import { AccessGate } from './AccessGate'
import { useIsAdmin } from './adminFlag'
import { MembershipContext, useMembershipState, type Membership } from './membership'
import { PharmacySwitcher } from './PharmacySwitcher'
import { useMyViewerLinks } from './viewerLinks'

/*
 * The viewer's own interface (044). A viewer account is not a team member: it follows pharmacies it is
 * linked to, reads their figures and changes nothing. No citizens' requests, no sales, no clock-in, no
 * face, no pharmacy settings, no subscription amount. The pages are the pharmacist's read-only screens
 * of the pharmacy chosen at the top, under the same /pro addresses.
 */

type SectionKey = 'stats' | 'transactions' | 'till' | 'money' | 'purchases' | 'suppliers' | 'customers' | 'stock' | 'expiry' | 'attendance' | 'team'
type NavKey = 'home' | SectionKey | 'links' | 'settings' | 'pharmacy'

const SECTIONS: { key: SectionKey; to: string; icon: LucideIcon }[] = [
  { key: 'stats', to: '/pro/stats', icon: BarChart3 },
  { key: 'transactions', to: '/pro/transactions', icon: Receipt },
  { key: 'till', to: '/pro/cash', icon: Wallet },
  { key: 'money', to: '/pro/money', icon: ArrowLeftRight },
  { key: 'purchases', to: '/pro/purchases', icon: ShoppingCart },
  { key: 'suppliers', to: '/pro/suppliers', icon: Truck },
  { key: 'customers', to: '/pro/customers', icon: UsersRound },
  { key: 'stock', to: '/pro/stock', icon: Package },
  { key: 'expiry', to: '/pro/expiry', icon: Hourglass },
  { key: 'attendance', to: '/pro/attendance', icon: ClipboardList },
  { key: 'team', to: '/pro/team', icon: Users },
]

/** The only addresses a viewer account opens; anything else goes back to the summary. */
const ALLOWED = ['/pro', '/pro/overview', '/pro/pharmacy', '/pro/links', '/pro/settings', ...SECTIONS.map((s) => s.to)]

function currentKey(pathname: string): NavKey | undefined {
  if (pathname === '/pro' || pathname === '/pro/overview') return 'home'
  if (pathname.startsWith('/pro/links')) return 'links'
  if (pathname.startsWith('/pro/settings')) return 'settings'
  if (pathname.startsWith('/pro/pharmacy')) return 'pharmacy'
  return SECTIONS.find((s) => pathname.startsWith(s.to))?.key
}

function Sidebar({ membership }: { membership: Membership | null }) {
  const { t } = useI18n()
  const { pathname } = useLocation()
  const navigate = useNavigate()
  const admin = useIsAdmin()
  const { links } = useMyViewerLinks()
  const invites = links.filter((l) => l.direction === 'incoming').length
  const current = currentKey(pathname)
  const tv = t.viewer
  const item = (key: NavKey, to: string, Icon: LucideIcon, label: string, badge = 0) => {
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
        <span className="flex-1">{label}</span>
        {badge > 0 && <span className={`min-w-6 rounded-full px-1.5 text-center text-xs leading-6 font-extrabold ${active ? 'bg-navy text-lime' : 'bg-lime text-navy'}`}>{badge}</span>}
      </Link>
    )
  }
  return (
    <aside className="sticky top-0 hidden h-dvh w-64 shrink-0 flex-col overflow-y-auto bg-navy p-4 text-white lg:flex">
      <div className="flex items-center gap-3 px-2 pt-2">
        <span className="flex size-11 items-center justify-center rounded-[14px] bg-white">
          <img src={logoMark} alt="" className="h-8 w-7" />
        </span>
        <div className="min-w-0">
          <p className="font-display text-lg leading-tight font-extrabold">{t.appName}</p>
          <p className="truncate text-xs text-lime">{tv.badge}</p>
        </div>
      </div>
      <nav aria-label={tv.navLabel} className="mt-6 flex flex-1 flex-col gap-1">
        {item('home', '/pro', LayoutGrid, tv.nav.home)}
        {item('links', '/pro/links', Link2, tv.nav.links, invites)}
        <div className="mt-4 px-2">
          <PharmacySwitcher dark />
          {membership && (
            <p className="mt-2 text-xs font-bold text-on-navy-muted">
              {tv.nav.sectionsOf} <bdi className="text-white">{membership.pharmacy.name}</bdi>
            </p>
          )}
        </div>
        {SECTIONS.map((s) => item(s.key, s.to, s.icon, tv.nav[s.key]))}
        <div className="mt-auto flex flex-col gap-1 pt-4">{item('settings', '/pro/settings', Settings, tv.nav.settings)}</div>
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

/** Phone: summary, the chosen pharmacy's sections, the links; the statistics in the middle. */
function MobileNav() {
  const { t } = useI18n()
  const { pathname } = useLocation()
  const { links } = useMyViewerLinks()
  const invites = links.filter((l) => l.direction === 'incoming').length
  const tv = t.viewer
  return (
    <div className="lg:hidden">
      <BottomNav
        label={tv.navLabel}
        current={pathname.startsWith('/pro/pharmacy') || SECTIONS.some((x) => x.key !== 'stats' && pathname.startsWith(x.to)) ? 'pharmacy' : currentKey(pathname)}
        items={[
          { key: 'home', label: tv.nav.homeShort, icon: LayoutGrid, to: '/pro' },
          { key: 'pharmacy', label: tv.nav.pharmacy, icon: Building2, to: '/pro/pharmacy' },
          {
            key: 'links',
            label: tv.nav.links,
            icon: Link2,
            to: '/pro/links',
            badge: invites,
            badgeLabel: tv.invitesWaiting.replace('{n}', String(invites)),
          },
          { key: 'settings', label: tv.nav.settings, icon: Settings, to: '/pro/settings' },
        ]}
        action={{ label: tv.nav.stats, icon: BarChart3, to: '/pro/stats' }}
      />
    </div>
  )
}

function ViewerContent({ membership, children }: { membership: Membership | null; children: ReactNode }) {
  const { pathname } = useLocation()
  const path = pathname.replace(/\/+$/, '') || '/pro'
  // One invoice (read only) is under the purchases list.
  if (!ALLOWED.includes(path) && !path.startsWith('/pro/purchases/')) return <Navigate to="/pro" replace />
  return membership?.status === 'active' ? <AccessGate membership={membership}>{children}</AccessGate> : <>{children}</>
}

/** Slim strips above the page (phone): back to the citizen side, and to /admin for a supervisor. */
function MobileStrips() {
  const { t } = useI18n()
  const admin = useIsAdmin()
  return (
    <>
      <Link
        to="/"
        onClick={() => setMode('citizen')}
        className="flex h-10 items-center justify-center gap-2 bg-white text-sm font-semibold text-teal-dark focus-visible:outline-2 focus-visible:-outline-offset-2 focus-visible:outline-teal lg:hidden"
      >
        <Smartphone size={16} aria-hidden="true" />
        {t.proNav.citizenView}
      </Link>
      {admin && (
        <Link
          to="/admin"
          className="flex h-10 items-center justify-center gap-2 bg-navy text-sm font-semibold text-lime focus-visible:outline-2 focus-visible:-outline-offset-2 focus-visible:outline-lime lg:hidden"
        >
          <ShieldCheck size={16} aria-hidden="true" />
          {t.admin.title}
        </Link>
      )}
    </>
  )
}

/** Every /pro page of a viewer account (the shell chosen by ProShell from the account kind). */
export function ViewerShell() {
  const { t } = useI18n()
  const state = useMembershipState()
  const { membership, refresh } = state
  const active = membership?.status === 'active' ? membership : null

  // The owner may unlink (or accept) while the viewer is looking: read the pharmacies again now and then.
  useEffect(() => {
    const timer = window.setInterval(() => void refresh(), 30_000)
    return () => window.clearInterval(timer)
  }, [refresh])
  useEffect(() => setMode('pro'), [])

  return (
    <MembershipContext.Provider value={state}>
      <div className="pro-v2 min-h-dvh bg-mist font-ui text-navy">
        <div className="lg:flex">
          <Sidebar membership={active} />
          <div className="pb-bottom-nav min-w-0 flex-1 lg:pb-12">
            <MobileStrips />
            <div className="px-4 pt-3 lg:hidden">
              <p className="rounded-control bg-navy px-3 py-2 text-sm font-bold text-lime">{t.viewer.badge}</p>
              <PharmacySwitcher className="mt-3" />
            </div>
            <PushPrompt text={t.viewer.pushText} className="mx-4 mt-4 lg:mx-8" />
            <ViewerContent membership={active}>
              <Outlet />
            </ViewerContent>
          </div>
        </div>
        <MobileNav />
      </div>
    </MembershipContext.Provider>
  )
}
