import { useAccountKind } from '../../auth/useAccountKind'
import { ViewerLinksPanel } from '../../pro/ViewerLinksPanel'
import { ViewerSettingsPage } from './ViewerPages'
import { useEffect, useState, type ReactNode } from 'react'
import { CreditCard, ChevronLeft, ChevronRight, LogOut, Package, House, Settings, ShieldCheck, ScanBarcode, Users } from 'lucide-react'
import { Link, Navigate, useNavigate, useSearchParams } from 'react-router'
import { DeleteAccount } from '../../components/DeleteAccount'
import { LanguageSwitcher } from '../../components/LanguageSwitcher'
import { Button } from '../../components/ui/Button'
import { getJoinCode, signOut, isManagerRole } from '../../data'
import { useIsAdmin } from '../../pro/adminFlag'
import { useI18n } from '../../i18n/context'
import { AttendancePanel } from '../../pro/AttendancePanel'
import { InvoiceSettingsPanel } from '../../pro/invoice/InvoiceSettingsPanel'
import { JoinCodeCard } from '../../pro/JoinCodeCard'
import { LeavePharmacy } from '../../pro/LeavePharmacy'
import { OwnershipPanel } from '../../pro/OwnershipPanel'
import { MembersPanel } from '../../pro/MembersPanel'
import { useMembership, type Membership } from '../../pro/membership'
import { PharmacyDetailsPanel } from '../../pro/PharmacyDetailsPanel'
import { PushSettings } from '../../pro/PushSettings'
import { ProPage } from '../../pro/ProPage'
import { RequestsPanel } from '../../pro/RequestsPanel'
import { SellTabs, StockTabs, TeamTabs } from '../../pro/HubTabs'
import { StockInButton } from '../../pro/StockInButton'
import { SellLogButton } from '../../pro/SellLogButton'
import { BackupPanel } from '../../pro/BackupPanel'
import { SaleLocationPanel } from '../../pro/SaleLocationPanel'
import { SaleSettingsPanel } from '../../pro/SaleSettingsPanel'
import { PurchaseSettingsPanel } from '../../pro/purchases/PurchaseSettingsPanel'
import { ShiftSettingsPanel } from '../../pro/ShiftSettingsPanel'
import { SettingsPanel } from '../../pro/SettingsPanel'
import { PricingPanel } from '../../pro/bgte/PricingPanel'
import { useRequests } from '../../pro/shell'
import { StockPanel, type StockFilter } from '../../pro/StockPanel'

/** Renders `children` for an active member (owner only if asked), otherwise back to /pro. */
function ActiveOnly({ ownerOnly = false, hideForViewer = false, children }: { ownerOnly?: boolean; hideForViewer?: boolean; children: (m: Membership) => ReactNode }) {
  const { membership, loading } = useMembership()
  if (loading) return null
  if (!membership || membership.status !== 'active' || (ownerOnly && membership.role === 'worker') || (hideForViewer && membership.role === 'viewer')) return <Navigate to="/pro" replace />
  return <>{children(membership)}</>
}

function RequestsContent() {
  const requests = useRequests()
  return <RequestsPanel requests={requests} />
}

export function RequestsPage() {
  const { t } = useI18n()
  return (
    <ActiveOnly hideForViewer>
      {(m) => (
        <ProPage title={t.proNav.sell} subtitle={<bdi>{m.pharmacy.name}</bdi>} icon={ScanBarcode} width="narrow" actions={<SellLogButton />}>
          <SellTabs />
          <RequestsContent />
        </ProPage>
      )}
    </ActiveOnly>
  )
}

const STOCK_FILTERS: StockFilter[] = ['all', 'low', 'out', 'noprice', 'unnamed']
const isStockFilter = (value: string | null): value is StockFilter => STOCK_FILTERS.some((f) => f === value)

export function StockPage() {
  const { t } = useI18n()
  const [params, setParams] = useSearchParams()
  const requested = params.get('filter')
  const filter: StockFilter = isStockFilter(requested) ? requested : 'all'
  return (
    <ActiveOnly>
      {(m) => (
        <ProPage title={t.proNav.stock} subtitle={<bdi>{m.pharmacy.name}</bdi>} icon={Package} actions={<StockInButton />}>
          <StockTabs />
          <StockPanel
            pharmacyId={m.pharmacy_id}
            canEdit={isManagerRole(m.role)}
            filter={filter}
            onFilterChange={(next) => setParams(next === 'all' ? {} : { filter: next }, { replace: true })}
          />
        </ProPage>
      )}
    </ActiveOnly>
  )
}

function JoinCode({ membership }: { membership: Membership }) {
  const [code, setCode] = useState<string | null>(null)
  useEffect(() => {
    // join_code is hidden from table reads; the owner gets it through an RPC.
    getJoinCode(membership.pharmacy_id)
      .then(setCode)
      .catch(() => undefined) // logged by the data layer
  }, [membership.pharmacy_id])
  return code ? <JoinCodeCard code={code} pharmacyName={membership.pharmacy.name} /> : null
}

export function TeamPage() {
  const { t } = useI18n()
  return (
    <ActiveOnly ownerOnly>
      {(m) => (
        <ProPage title={t.proNav.teamHub} subtitle={<bdi>{m.pharmacy.name}</bdi>} icon={Users}>
          <TeamTabs />
          <div className="grid gap-4 lg:grid-cols-[minmax(0,1fr)_minmax(0,2fr)] lg:items-start">
            {isManagerRole(m.role) && <JoinCode membership={m} />}
            <MembersPanel pharmacyId={m.pharmacy_id} pharmacyName={m.pharmacy.name} readOnly={!isManagerRole(m.role)} isPrimary={m.role === 'owner'} />
            {isManagerRole(m.role) && <OwnershipPanel pharmacyId={m.pharmacy_id} />}
            {isManagerRole(m.role) && <ViewerLinksPanel pharmacyId={m.pharmacy_id} />}
          </div>
        </ProPage>
      )}
    </ActiveOnly>
  )
}

export function AttendancePage() {
  const { t } = useI18n()
  return (
    <ActiveOnly ownerOnly>
      {(m) => (
        <ProPage title={t.proNav.teamHub} subtitle={<bdi>{m.pharmacy.name}</bdi>} icon={Users}>
          <TeamTabs />
          <AttendancePanel pharmacyId={m.pharmacy_id} />
        </ProPage>
      )}
    </ActiveOnly>
  )
}

export function AccountSection() {
  const { t, dir } = useI18n()
  const navigate = useNavigate()
  const { membership } = useMembership()
  const [busy, setBusy] = useState(false)
  const admin = useIsAdmin()
  const Chevron = dir === 'rtl' ? ChevronLeft : ChevronRight
  const row =
    'flex min-h-14 items-center gap-3 rounded-control px-3 hover:bg-mist focus-visible:outline-2 focus-visible:outline-teal'
  return (
    <section className="flex flex-col gap-1 rounded-card bg-white p-3">
      <h2 className="px-3 pt-2 pb-1 text-lg">{t.proSettings.account}</h2>
      {membership?.status === 'active' && membership.role !== 'viewer' && (
        <Link to="/pro/subscription" className={row}>
          <CreditCard size={20} aria-hidden="true" className="text-teal-dark" />
          <span className="flex-1 font-semibold">{t.subscription.title}</span>
          <Chevron size={18} aria-hidden="true" className="text-slate" />
        </Link>
      )}
      {admin && (
        <Link to="/admin" className={row}>
          <ShieldCheck size={20} aria-hidden="true" className="text-teal-dark" />
          <span className="flex-1 font-semibold">{t.admin.title}</span>
          <Chevron size={18} aria-hidden="true" className="text-slate" />
        </Link>
      )}
      <div className="flex min-h-14 flex-wrap items-center gap-3 px-3">
        <span className="flex-1 font-semibold">{t.proSettings.language}</span>
        <LanguageSwitcher />
      </div>
      <Link to="/" className={row}>
        <House size={20} aria-hidden="true" className="text-teal-dark" />
        <span className="flex-1 font-semibold">{t.proSettings.citizenView}</span>
        <Chevron size={18} aria-hidden="true" className="text-slate" />
      </Link>
      <Link to="/privacy" className={row}>
        <ShieldCheck size={20} aria-hidden="true" className="text-teal-dark" />
        <span className="flex-1 font-semibold">{t.privacy.title}</span>
        <Chevron size={18} aria-hidden="true" className="text-slate" />
      </Link>
      <Button
        variant="danger"
        icon={LogOut}
        loading={busy}
        className="mt-1 justify-start"
        onClick={async () => {
          setBusy(true)
          await signOut()
          navigate('/login', { replace: true })
        }}
      >
        {busy ? t.pro.signingOut : t.pro.signOut}
      </Button>
      <DeleteAccount />
    </section>
  )
}

/** Settings: the pharmacy (owner) and the account (everyone, also before joining a pharmacy). */
export function SettingsPage() {
  const { kind } = useAccountKind()
  if (kind === 'viewer') return <ViewerSettingsPage />
  return <PharmacistSettingsPage />
}

function PharmacistSettingsPage() {
  const { t } = useI18n()
  const { membership, refresh } = useMembership()
  const owner = membership?.status === 'active' && isManagerRole(membership.role)
  return (
    <ProPage title={t.pro.tabs.settings} subtitle={membership ? <bdi>{membership.pharmacy.name}</bdi> : undefined} icon={Settings}>
      <div className="grid gap-4 lg:grid-cols-[minmax(0,3fr)_minmax(0,2fr)] lg:items-start">
        {owner && membership ? (
          <div className="flex min-w-0 flex-col gap-4">
            <PharmacyDetailsPanel membership={membership} onSaved={() => void refresh()} />
            <SettingsPanel membership={membership} onSaved={() => void refresh()} />
            <SaleSettingsPanel key={membership.pharmacy_id} pharmacyId={membership.pharmacy_id} />
            <ShiftSettingsPanel key={`shifts-${membership.pharmacy_id}`} pharmacyId={membership.pharmacy_id} />
            <SaleLocationPanel key={`location-${membership.pharmacy_id}`} pharmacyId={membership.pharmacy_id} />
            <InvoiceSettingsPanel key={`invoice-${membership.pharmacy_id}`} pharmacyId={membership.pharmacy_id} />
            <PurchaseSettingsPanel key={`purchases-${membership.pharmacy_id}`} pharmacyId={membership.pharmacy_id} />
            <PricingPanel pharmacyId={membership.pharmacy_id} />
            <BackupPanel membership={membership} />
          </div>
        ) : null}
        {membership?.status === 'active' && (membership.role === 'worker' || membership.role === 'co_owner') ? (
          <div className="flex min-w-0 flex-col gap-4">
            <LeavePharmacy membership={membership} />
          </div>
        ) : null}
        <div className="flex min-w-0 flex-col gap-4">
          {membership?.status === 'active' && <PushSettings />}
          <AccountSection />
        </div>
      </div>
    </ProPage>
  )
}
