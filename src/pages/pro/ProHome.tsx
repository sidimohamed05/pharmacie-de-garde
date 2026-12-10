import {
  BriefcaseMedical,
  ClipboardCheck,
  Clock,
  KeyRound,
  LoaderCircle,
  LogOut,
  Package,
  Settings,
  Store,
  Users,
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

type Tab = 'stock' | 'team' | 'attendance' | 'settings'
const OWNER_TABS: { key: Tab; icon: LucideIcon }[] = [
  { key: 'stock', icon: Package },
  { key: 'team', icon: Users },
  { key: 'attendance', icon: ClipboardCheck },
  { key: 'settings', icon: Settings },
]

const STOCK_FILTERS: StockFilter[] = ['all', 'low', 'out']
function isStockFilter(value: string | null): value is StockFilter {
  return STOCK_FILTERS.some((f) => f === value)
}

function isTab(value: string | null): value is Tab {
  return OWNER_TABS.some((tab) => tab.key === value)
}

function Tabs({ current, onChange }: { current: Tab; onChange: (tab: Tab) => void }) {
  const { t } = useI18n()
  return (
    // Baseline drawn as an inset line (not a border) so the selected underline can sit on it
    // without overflowing: no vertical scrollbar, and the horizontal one stays hidden on small screens.
    <div
      role="tablist"
      aria-label={t.pro.tabs.label}
      className="flex gap-1 overflow-x-auto overflow-y-hidden shadow-[inset_0_-1px_0_var(--color-line)] [scrollbar-width:none] [&::-webkit-scrollbar]:hidden"
    >
      {OWNER_TABS.map(({ key, icon: Icon }) => {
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

function Dashboard({ membership, onChanged }: { membership: Membership; onChanged: () => void }) {
  const [params, setParams] = useSearchParams()
  const isOwner = membership.role === 'owner'
  const requested = params.get('tab')
  const tab: Tab = isOwner && isTab(requested) ? requested : 'stock'

  const requestedFilter = params.get('filter')
  const stockFilter: StockFilter = isStockFilter(requestedFilter) ? requestedFilter : 'all'
  const tabsRef = useRef<HTMLDivElement>(null)

  const choose = (next: Tab) => setParams(next === 'stock' ? {} : { tab: next }, { replace: true })
  const chooseFilter = (next: StockFilter) => setParams(next === 'all' ? {} : { filter: next }, { replace: true })
  const openStockAlerts = (next: 'low' | 'out') => {
    chooseFilter(next)
    tabsRef.current?.scrollIntoView({ behavior: 'smooth', block: 'start' })
  }

  return (
    <>
      <PharmacySummary membership={membership} />
      <SummaryTiles membership={membership} onStockAlerts={openStockAlerts} />
      <QuickActions membership={membership} />
      {isOwner ? (
        <>
          <div ref={tabsRef} className="scroll-mt-4">
            <Tabs current={tab} onChange={choose} />
          </div>
          <div role="tabpanel" id={`panel-${tab}`} aria-labelledby={`tab-${tab}`} className="flex flex-col gap-4">
            {tab === 'stock' && <StockPanel pharmacyId={membership.pharmacy_id} canEdit filter={stockFilter} onFilterChange={chooseFilter} />}
            {tab === 'team' && <TeamTab membership={membership} />}
            {tab === 'attendance' && <AttendancePanel pharmacyId={membership.pharmacy_id} />}
            {tab === 'settings' && (
              <>
                <PharmacyDetailsPanel membership={membership} onSaved={onChanged} />
                <SettingsPanel membership={membership} onSaved={onChanged} />
              </>
            )}
          </div>
        </>
      ) : (
        <StockPanel pharmacyId={membership.pharmacy_id} canEdit={false} />
      )}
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
