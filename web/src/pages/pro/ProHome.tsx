import {
  BellRing,
  BriefcaseMedical,
  CalendarCheck,
  ClipboardCheck,
  Clock,
  KeyRound,
  LoaderCircle,
  LogOut,
  Package,
  Settings,
  Store,
  Users,
  X,
  type LucideIcon,
} from 'lucide-react'
import { useEffect, useRef, useState } from 'react'
import { Link, useNavigate, useSearchParams } from 'react-router'
import { useAuth } from '../../auth/context'
import { Alert, Button } from '../../components/Form'
import { Phone } from '../../components/Numbers'
import { Template } from '../../components/Template'
import { useI18n } from '../../i18n/context'
import { isQuartier } from '../../lib/quartiers'
import { supabase } from '../../lib/supabase'
import { proErrorMessage } from '../../pro/errors'
import { JoinCodeCard } from '../../pro/JoinCodeCard'
import { MembersPanel } from '../../pro/MembersPanel'
import { StockPanel, type StockFilter } from '../../pro/StockPanel'
import { SettingsPanel } from '../../pro/SettingsPanel'
import { PharmacyDetailsPanel } from '../../pro/PharmacyDetailsPanel'
import { QuickActions, SummaryTiles } from '../../pro/DashboardTop'
import { AttendancePanel } from '../../pro/AttendancePanel'
import { useMembership, type Membership } from '../../pro/membership'
import { useReservationRequests, type ReservationRequests } from '../../pro/requests'
import { RequestsPanel } from '../../pro/RequestsPanel'
import { Num } from '../../components/Numbers'

function useDisplayName(): string {
  const { user } = useAuth()
  const [fullName, setFullName] = useState<string | null>(null)
  useEffect(() => {
    if (!user) return
    supabase
      .from('profiles')
      .select('full_name')
      .eq('id', user.id)
      .maybeSingle()
      .then(({ data }) => setFullName(data?.full_name ?? null))
  }, [user])
  return fullName ?? (user?.user_metadata?.full_name as string | undefined) ?? user?.email ?? ''
}

function SignOutButton() {
  const { t } = useI18n()
  const navigate = useNavigate()
  const [busy, setBusy] = useState(false)
  return (
    <Button
      variant="secondary"
      loading={busy}
      loadingLabel={t.pro.signingOut}
      onClick={async () => {
        setBusy(true)
        await supabase.auth.signOut()
        navigate('/login', { replace: true })
      }}
    >
      <LogOut size={18} aria-hidden="true" />
      {t.pro.signOut}
    </Button>
  )
}

function ChoiceCard({ to, icon: Icon, title, text }: { to: string; icon: LucideIcon; title: string; text: string }) {
  return (
    <Link
      to={to}
      className="flex items-start gap-4 rounded-lg border border-line bg-surface p-5 hover:border-accent hover:bg-accent-soft focus-visible:outline-2 focus-visible:outline-primary"
    >
      <span className="flex size-11 shrink-0 items-center justify-center rounded-md border border-line bg-accent-soft">
        <Icon size={22} aria-hidden="true" className="text-primary" />
      </span>
      <span className="flex flex-col gap-1">
        <span className="text-lg font-semibold">{title}</span>
        <span className="text-fg-muted">{text}</span>
      </span>
    </Link>
  )
}

function Onboarding() {
  const { t } = useI18n()
  return (
    <>
      <p className="text-fg-muted">{t.pro.onboardingText}</p>
      <div className="grid gap-3 md:grid-cols-2">
        <ChoiceCard to="/pro/create" icon={Store} title={t.pro.ownerCardTitle} text={t.pro.ownerCardText} />
        <ChoiceCard to="/pro/join" icon={KeyRound} title={t.pro.workerCardTitle} text={t.pro.workerCardText} />
      </div>
    </>
  )
}

function Pending({ membership, onCancelled }: { membership: Membership; onCancelled: () => void }) {
  const { t } = useI18n()
  const { user } = useAuth()
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<string | null>(null)

  const cancel = async () => {
    setBusy(true)
    setError(null)
    // RLS lets a worker delete their own membership row.
    const { error } = await supabase
      .from('pharmacy_members')
      .delete()
      .eq('pharmacy_id', membership.pharmacy_id)
      .eq('user_id', user!.id)
    setBusy(false)
    if (error) setError(proErrorMessage(error, t))
    else onCancelled()
  }

  return (
    <section className="flex flex-col gap-4 rounded-lg border border-line bg-surface p-5">
      <h2 className="inline-flex items-center gap-2 text-lg font-semibold text-warning">
        <Clock size={20} aria-hidden="true" />
        {t.pro.pendingTitle}
      </h2>
      <p>
        <Template text={t.pro.pendingText} values={{ name: <bdi className="font-medium">{membership.pharmacy.name}</bdi> }} />
      </p>
      <p className="inline-flex items-center gap-2 text-sm text-fg-muted">
        <LoaderCircle size={16} aria-hidden="true" className="motion-safe:animate-spin" />
        {t.common.loading}
      </p>
      {error && <Alert kind="error">{error}</Alert>}
      <div>
        <Button variant="secondary" onClick={cancel} loading={busy} loadingLabel={t.pro.cancelling}>
          {t.pro.cancelRequest}
        </Button>
      </div>
    </section>
  )
}

type Tab = 'stock' | 'requests' | 'team' | 'attendance' | 'settings'
type TabDef = { key: Tab; icon: LucideIcon }
const OWNER_TABS: TabDef[] = [
  { key: 'stock', icon: Package },
  { key: 'requests', icon: CalendarCheck },
  { key: 'team', icon: Users },
  { key: 'attendance', icon: ClipboardCheck },
  { key: 'settings', icon: Settings },
]
const WORKER_TABS: TabDef[] = [
  { key: 'stock', icon: Package },
  { key: 'requests', icon: CalendarCheck },
]

const STOCK_FILTERS: StockFilter[] = ['all', 'low', 'out']
function isStockFilter(value: string | null): value is StockFilter {
  return STOCK_FILTERS.some((f) => f === value)
}

function isTab(value: string | null, tabs: TabDef[]): value is Tab {
  return tabs.some((tab) => tab.key === value)
}

function Tabs({ tabs, current, onChange, requestCount }: { tabs: TabDef[]; current: Tab; onChange: (tab: Tab) => void; requestCount: number }) {
  const { t } = useI18n()
  return (
    // Baseline drawn as an inset line (not a border) so the selected underline can sit on it
    // without overflowing: no vertical scrollbar, and the horizontal one stays hidden on small screens.
    <div
      role="tablist"
      aria-label={t.pro.tabs.label}
      className="flex gap-1 overflow-x-auto overflow-y-hidden shadow-[inset_0_-1px_0_var(--color-line)] [scrollbar-width:none] [&::-webkit-scrollbar]:hidden"
    >
      {tabs.map(({ key, icon: Icon }) => {
        const selected = key === current
        return (
          <button
            key={key}
            id={`tab-${key}`}
            type="button"
            role="tab"
            aria-selected={selected}
            aria-controls={`panel-${key}`}
            onClick={() => onChange(key)}
            className={`inline-flex h-11 shrink-0 items-center gap-2 border-b-2 px-3 text-sm font-medium ${
              selected ? 'border-accent text-fg' : 'border-transparent text-fg-muted hover:text-fg'
            }`}
          >
            <Icon size={18} aria-hidden="true" className={selected ? 'text-primary' : undefined} />
            {t.pro.tabs[key]}
            {key === 'requests' && requestCount > 0 && (
              <span className="min-w-5 rounded-full bg-closed px-1.5 text-center text-xs leading-5 font-semibold text-white">
                <Num value={requestCount} />
              </span>
            )}
          </button>
        )
      })}
    </div>
  )
}

/** One line under the greeting: pharmacy name, then role, quartier, phone. */
function PharmacySummary({ membership }: { membership: Membership }) {
  const { t } = useI18n()
  const { pharmacy } = membership
  return (
    <section className="flex flex-col gap-1">
      <h2 className="inline-flex items-center gap-2 font-semibold">
        <BriefcaseMedical size={18} aria-hidden="true" className="shrink-0 text-primary" />
        <bdi>{pharmacy.name}</bdi>
      </h2>
      <dl className="flex flex-wrap gap-x-5 gap-y-1 text-sm">
        <div className="flex gap-2">
          <dt className="text-fg-muted">{t.pro.yourRole}</dt>
          <dd className="font-medium">{membership.role === 'owner' ? t.pro.roleOwner : t.pro.roleWorker}</dd>
        </div>
        {isQuartier(pharmacy.quartier) && (
          <div className="flex gap-2">
            <dt className="text-fg-muted">{t.pro.quartier}</dt>
            <dd>{t.quartiers[pharmacy.quartier]}</dd>
          </div>
        )}
        {pharmacy.phone && (
          <div className="flex gap-2">
            <dt className="text-fg-muted">{t.pro.phone}</dt>
            <dd>
              <Phone value={pharmacy.phone} />
            </dd>
          </div>
        )}
      </dl>
    </section>
  )
}

function TeamTab({ membership }: { membership: Membership }) {
  const [code, setCode] = useState<string | null>(null)
  useEffect(() => {
    // join_code is hidden from table reads; the owner gets it through an RPC.
    supabase.rpc('get_join_code', { p_pharmacy_id: membership.pharmacy_id }).then(({ data, error }) => {
      if (error) console.error('[join-code]', error)
      setCode((data as string | null) ?? null)
    })
  }, [membership.pharmacy_id])
  return (
    <>
      {code && <JoinCodeCard code={code} pharmacyName={membership.pharmacy.name} />}
      <MembersPanel pharmacyId={membership.pharmacy_id} />
    </>
  )
}

/** A request arrived while /pro was open: banner (besides the sound), until seen or hidden. */
function NewRequestBanner({ requests, onView }: { requests: ReservationRequests; onView: () => void }) {
  const { t } = useI18n()
  const r = requests.alert
  if (!r) return null
  return (
    <div role="alert" className="flex items-start gap-3 rounded-lg border-2 border-accent bg-accent-soft p-4">
      <BellRing size={22} aria-hidden="true" className="mt-0.5 shrink-0 text-primary motion-safe:animate-bounce" />
      <div className="min-w-0 flex-1">
        <p className="font-semibold">{t.requests.newAlert}</p>
        <p className="text-sm">
          <Template text={t.requests.newAlertText} values={{ name: <bdi>{r.customer_name}</bdi>, medicine: <bdi dir="ltr">{r.medicine.name}</bdi> }} />
        </p>
        <Button className="mt-2" onClick={onView}>
          {t.requests.view}
        </Button>
      </div>
      <button
        type="button"
        onClick={requests.dismissAlert}
        aria-label={t.requests.dismiss}
        title={t.requests.dismiss}
        className="flex size-11 shrink-0 items-center justify-center rounded-md text-fg-muted hover:text-fg"
      >
        <X size={18} aria-hidden="true" />
      </button>
    </div>
  )
}

function Dashboard({ membership, onChanged }: { membership: Membership; onChanged: () => void }) {
  const [params, setParams] = useSearchParams()
  const isOwner = membership.role === 'owner'
  const tabs = isOwner ? OWNER_TABS : WORKER_TABS
  const requested = params.get('tab')
  const tab: Tab = isTab(requested, tabs) ? requested : 'stock'
  const requests = useReservationRequests(membership.pharmacy_id)

  const requestedFilter = params.get('filter')
  const stockFilter: StockFilter = isStockFilter(requestedFilter) ? requestedFilter : 'all'
  const tabsRef = useRef<HTMLDivElement>(null)

  const choose = (next: Tab) => setParams(next === 'stock' ? {} : { tab: next }, { replace: true })
  const chooseFilter = (next: StockFilter) => setParams(next === 'all' ? {} : { filter: next }, { replace: true })
  const openStockAlerts = (next: 'low' | 'out') => {
    chooseFilter(next)
    tabsRef.current?.scrollIntoView({ behavior: 'smooth', block: 'start' })
  }

  const viewRequests = () => {
    requests.dismissAlert()
    choose('requests')
    tabsRef.current?.scrollIntoView({ behavior: 'smooth', block: 'start' })
  }

  return (
    <>
      <PharmacySummary membership={membership} />
      <NewRequestBanner requests={requests} onView={viewRequests} />
      <SummaryTiles membership={membership} onStockAlerts={openStockAlerts} />
      <QuickActions membership={membership} />
      <div ref={tabsRef} className="scroll-mt-4">
        <Tabs tabs={tabs} current={tab} onChange={choose} requestCount={requests.pendingCount} />
      </div>
      <div role="tabpanel" id={`panel-${tab}`} aria-labelledby={`tab-${tab}`} className="flex flex-col gap-4">
        {tab === 'requests' && <RequestsPanel requests={requests} />}
        {isOwner ? (
          <>
            {tab === 'stock' && <StockPanel pharmacyId={membership.pharmacy_id} canEdit filter={stockFilter} onFilterChange={chooseFilter} />}
            {tab === 'team' && <TeamTab membership={membership} />}
            {tab === 'attendance' && <AttendancePanel pharmacyId={membership.pharmacy_id} />}
            {tab === 'settings' && (
              <>
                <PharmacyDetailsPanel membership={membership} onSaved={onChanged} />
                <SettingsPanel membership={membership} onSaved={onChanged} />
              </>
            )}
          </>
        ) : (
          tab === 'stock' && <StockPanel pharmacyId={membership.pharmacy_id} canEdit={false} />
        )}
      </div>
    </>
  )
}

export function ProHome() {
  const { t } = useI18n()
  const name = useDisplayName()
  const { membership, loading, refresh } = useMembership()

  return (
    <main className="mx-auto flex max-w-3xl flex-col gap-4 px-4 py-8">
      <h1 className="text-xl font-semibold">
        <Template text={t.pro.hello} values={{ name: <bdi>{name}</bdi> }} />
      </h1>
      {loading ? (
        <p className="inline-flex items-center gap-2 text-fg-muted">
          <LoaderCircle size={18} aria-hidden="true" className="motion-safe:animate-spin" />
          {t.common.loading}
        </p>
      ) : !membership ? (
        <Onboarding />
      ) : membership.status === 'pending' ? (
        <Pending membership={membership} onCancelled={refresh} />
      ) : (
        <Dashboard membership={membership} onChanged={refresh} />
      )}
      <div className="border-t border-line pt-4">
        <SignOutButton />
      </div>
    </main>
  )
}
