import { useEffect, useState, type ReactNode } from 'react'
import { Bell, Check, Clock, KeyRound, LoaderCircle, LogIn, LogOut, Package, Phone as PhoneIcon, ScanBarcode, ScanFace, Receipt, Settings, Store, TriangleAlert, type LucideIcon, Wallet, ShoppingCart, Truck, ArrowLeftRight, UsersRound } from 'lucide-react'
import { HolderLine } from '../../citizen/HolderLine'
import { Link, Navigate, useSearchParams } from 'react-router'
import { useAuth } from '../../auth/context'
import { Alert } from '../../components/Form'
import { Num, TimeOfDay } from '../../components/Numbers'
import { Plural, Template } from '../../components/Template'
import { Button } from '../../components/ui/Button'
import { acceptReservation, cancelJoinRequest, getMyFullName, signupInfo, getPharmacyStatus, reservationStatusAt, subscribePharmacyStatus, type MySubscription, type Reservation, isManagerRole } from '../../data'
import { usePreloadFace } from '../../face/usePreloadFace'
import { useLiveQuery } from '../../hooks/useLiveQuery'
import { useI18n } from '../../i18n/context'
import { telUrl } from '../../lib/links'
import { reservationErrorMessage } from '../../lib/reservationErrors'
import { proErrorMessage } from '../../pro/errors'
import { ExpiryCountdown } from '../../pro/ExpiryCountdown'
import { useAdminStatusState } from '../../pro/adminFlag'
import { useMembership, type Membership } from '../../pro/membership'
import { ProPage } from '../../pro/ProPage'
import { RejectForm, RequestsPanel, type Feedback } from '../../pro/RequestsPanel'
import { isStaleError } from '../../pro/requests'
import { useRequests } from '../../pro/shell'
import { useSubscription } from '../../pro/subscription'
import { SubscriptionNotice } from '../../pro/SubscriptionPanel'
import { SubscriptionView } from './SubscriptionPage'
import { useMyPresence, usePresentCount, useStockAlerts } from '../../pro/summary'
import { ExpiryCard } from '../../pro/ExpiryCard'
import { StatsCard } from '../../pro/stats/StatsCard'
import { DueInvoicesCard } from '../../pro/purchases/DueInvoicesCard'
import { useMayCredit } from '../../pro/parties/useMayCredit'

function useDisplayName(): string {
  const { user } = useAuth()
  const [fullName, setFullName] = useState<string | null>(null)
  useEffect(() => {
    if (!user) return
    getMyFullName(user.id)
      .then(setFullName)
      .catch(() => undefined) // logged by the data layer; the email is shown instead
  }, [user])
  return fullName ?? (user?.user_metadata?.full_name as string | undefined) ?? user?.email ?? ''
}

// ---------------------------------------------------------------------------- no pharmacy yet

function ChoiceCard({ to, icon: Icon, title, text }: { to: string; icon: LucideIcon; title: string; text: string }) {
  return (
    <Link
      to={to}
      className="flex items-start gap-4 rounded-card bg-white p-5 shadow-float hover:ring-2 hover:ring-teal focus-visible:outline-3 focus-visible:outline-teal"
    >
      <span className="flex size-12 shrink-0 items-center justify-center rounded-2xl bg-lime text-navy">
        <Icon size={24} aria-hidden="true" />
      </span>
      <span className="flex flex-col gap-1">
        <span className="font-display text-lg font-extrabold">{title}</span>
        <span className="text-sm text-slate">{text}</span>
      </span>
    </Link>
  )
}

function Onboarding({ name }: { name: string }) {
  const { t } = useI18n()
  return (
    <ProPage title={<Template text={t.pro.hello} values={{ name: <bdi>{name}</bdi> }} />} subtitle={t.pro.onboardingText} back={null} width="narrow">
      <div className="grid gap-3 md:grid-cols-2">
        <ChoiceCard to="/pro/create" icon={Store} title={t.pro.ownerCardTitle} text={t.pro.ownerCardText} />
        <ChoiceCard to="/pro/join" icon={KeyRound} title={t.pro.workerCardTitle} text={t.pro.workerCardText} />
      </div>
      <SignOutLink />
    </ProPage>
  )
}

function SignOutLink() {
  const { t } = useI18n()
  return (
    <Link to="/pro/settings" className="self-center text-sm font-semibold text-teal-dark hover:underline">
      {t.proNav.settings}
    </Link>
  )
}

function Pending({ membership, name }: { membership: Membership; name: string }) {
  const { t } = useI18n()
  const { user } = useAuth()
  const { refresh } = useMembership()
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<string | null>(null)

  const cancel = async () => {
    setBusy(true)
    setError(null)
    try {
      await cancelJoinRequest(membership.pharmacy_id, user!.id)
      await refresh()
    } catch (e) {
      setError(proErrorMessage(e, t))
      setBusy(false)
    }
  }

  return (
    <ProPage title={<Template text={t.pro.hello} values={{ name: <bdi>{name}</bdi> }} />} back={null} width="narrow">
      <section className="flex flex-col gap-4 rounded-card bg-white p-5 shadow-float">
        <h2 className="flex items-center gap-2 text-lg text-warn-ink">
          <Clock size={20} aria-hidden="true" />
          {t.pro.pendingTitle}
        </h2>
        <p>
          <Template text={t.pro.pendingText} values={{ name: <bdi className="font-semibold">{membership.pharmacy.name}</bdi> }} />
        </p>
        <p className="inline-flex items-center gap-2 text-sm text-slate">
          <LoaderCircle size={16} aria-hidden="true" className="motion-safe:animate-spin" />
          {t.common.loading}
        </p>
        {error && <Alert kind="error">{error}</Alert>}
        <Button variant="ghost" onClick={cancel} loading={busy} className="self-start">
          {t.pro.cancelRequest}
        </Button>
      </section>
      <SignOutLink />
    </ProPage>
  )
}

// ---------------------------------------------------------------------------- dashboard

/** Navy header: pharmacy, open / closed live, my shift and the clock-in / out button. */
function StatusHeader({ membership, name }: { membership: Membership; name: string }) {
  const { t } = useI18n()
  const { user } = useAuth()
  const status = useLiveQuery(membership.pharmacy_id, () => getPharmacyStatus(membership.pharmacy_id), (cb) => subscribePharmacyStatus(membership.pharmacy_id, cb))
  const myPresence = useMyPresence(membership.pharmacy_id, user?.id)
  // A supervisor does not clock in and has no face: no presence, no « enrol your face » button.
  const me = membership.role === 'viewer' ? null : myPresence
  const open = status.state === 'ok' ? Boolean(status.data?.is_open) : null
  const shift = me?.shift ?? null
  const enrolled = me?.face?.enrolled ?? false

  let detail: ReactNode = null
  if (shift) detail = <Template text={open ? t.proHome.sinceVisible : t.proHome.since} values={{ time: <TimeOfDay iso={shift.check_in_at} /> }} />
  else if (me) detail = enrolled ? t.proHome.notIn : t.presence.enrollFirst
  if (!shift && open === false && me) detail = enrolled ? t.proHome.closedHint : t.presence.enrollFirst

  return (
    <header className="relative overflow-hidden bg-navy px-5 pt-4.5 pb-18 text-white lg:rounded-b-[28px] lg:px-8 lg:pt-8 lg:pb-8">
      <span aria-hidden="true" className="absolute -top-30 -left-20 size-60 rounded-full bg-teal opacity-30" />
      <div className="relative flex items-center justify-between gap-3">
        <div className="min-w-0">
          <p className="truncate text-xs text-on-navy-muted">
            <Template text={t.pro.hello} values={{ name: <bdi>{name}</bdi> }} />
          </p>
          <h1 className="truncate font-display text-[22px] leading-tight font-extrabold lg:text-[28px]">
            <bdi>{membership.pharmacy.name}</bdi>
          </h1>
        </div>
        <Link
          to="/pro/settings"
          aria-label={t.proNav.settings}
          title={t.proNav.settings}
          className="flex size-11 shrink-0 items-center justify-center rounded-control border border-white/20 bg-white/8 text-white hover:bg-white/15 focus-visible:outline-2 focus-visible:outline-lime lg:hidden"
        >
          <Settings size={20} aria-hidden="true" />
        </Link>
      </div>

      <div className="relative mt-4.5 flex items-center justify-between gap-3 rounded-[20px] bg-white/10 px-3.5 py-3" aria-live="polite">
        <div className="flex min-w-0 items-center gap-2.5">
          {open === null ? (
            <span aria-hidden="true" className="size-3 rounded-full bg-white/30" />
          ) : open ? (
            <span aria-hidden="true" className="size-3 shrink-0 rounded-full bg-lime shadow-[0_0_0_6px_rgba(227,243,74,.22)]" />
          ) : (
            <span aria-hidden="true" className="size-3 shrink-0 rounded-full border-2 border-on-navy-muted" />
          )}
          <div className="min-w-0">
            <p className={`text-[15px] font-bold ${open ? 'text-lime' : 'text-white'}`}>
              {open === null ? t.common.loading : open ? t.proHome.open : t.proHome.closed}
            </p>
            {detail && <p className="text-xs text-on-navy-muted">{detail}</p>}
          </div>
        </div>
        {me &&
          (!enrolled ? (
            <Link to="/pro/face" className="inline-flex h-11 shrink-0 items-center gap-1.5 rounded-[12px] bg-lime px-3.5 text-[13px] font-bold text-navy focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-lime">
              <ScanFace size={18} aria-hidden="true" />
              {t.proHome.enroll}
            </Link>
          ) : shift ? (
            <Link to="/pro/clock" className="inline-flex h-11 shrink-0 items-center gap-1.5 rounded-[12px] bg-white px-3.5 text-[13px] font-bold text-navy focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-lime">
              <LogOut size={18} aria-hidden="true" />
              {t.proHome.leave}
            </Link>
          ) : (
            <Link to="/pro/clock" className="inline-flex h-11 shrink-0 items-center gap-1.5 rounded-[12px] bg-lime px-3.5 text-[13px] font-bold text-navy focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-lime">
              <LogIn size={18} aria-hidden="true" />
              {t.proHome.arrive}
            </Link>
          ))}
      </div>
      {membership.pharmacy.demo_mode && (
        <p className="relative mt-3 flex items-start gap-2 text-xs text-on-navy-muted">
          <TriangleAlert size={14} aria-hidden="true" className="mt-0.5 shrink-0 text-lime" />
          {t.presence.demoActive}
        </p>
      )}
    </header>
  )
}

/** Lime card: the oldest request still waiting, answered right here. */
function NewRequestCard({ r, waiting, onFeedback }: { r: Reservation; waiting: number; onFeedback: (f: Feedback) => void }) {
  const { t } = useI18n()
  const { act, dismissAlert } = useRequests()
  const [busy, setBusy] = useState(false)
  const [rejecting, setRejecting] = useState(false)

  const accept = async () => {
    setBusy(true)
    onFeedback(null)
    try {
      await act(() => acceptReservation(r.id))
      dismissAlert()
      onFeedback({ kind: 'success', text: t.requests.acceptedDone })
    } catch (e) {
      onFeedback({ kind: isStaleError(e) ? 'info' : 'error', text: reservationErrorMessage(e, t) })
    } finally {
      setBusy(false)
    }
  }

  return (
    <section aria-label={t.requests.newAlert} className="rounded-[24px] bg-lime p-4 text-navy shadow-float">
      <div className="flex items-center justify-between gap-2">
        <p className="flex items-center gap-2 text-[13px] font-bold">
          <Bell size={18} strokeWidth={2.2} aria-hidden="true" />
          <Template text={t.proHome.newRequest} values={{ time: <TimeOfDay iso={r.created_at} /> }} />
        </p>
        <span className="rounded-full bg-navy px-2.5 py-1 text-xs font-bold text-lime">
          <Plural n={waiting} forms={t.proHome.waiting} />
        </span>
      </div>
      <p className="mt-2.5 font-display text-xl leading-tight font-extrabold">
        <bdi dir="ltr">
          {r.medicine.name} × <Num value={r.quantity} />
        </bdi>
      </p>
      {r.medicine.holder && <HolderLine holder={r.medicine.holder} />}
      <p className="mt-0.5 text-[13px]">
        <bdi>{r.customer_name}</bdi>
      </p>
      {r.expires_at && (
        <p className="mt-2">
          <ExpiryCountdown iso={r.expires_at} />
        </p>
      )}
      {r.note && (
        <p className="mt-1 text-[13px]">
          <bdi>{r.note}</bdi>
        </p>
      )}
      {rejecting ? (
        <div className="mt-3">
          <RejectForm
            r={r}
            onCancel={() => setRejecting(false)}
            onDone={(f) => {
              setRejecting(false)
              dismissAlert()
              onFeedback(f)
            }}
          />
        </div>
      ) : (
        <div className="mt-3 flex gap-2">
          <button
            type="button"
            onClick={accept}
            disabled={busy}
            className="flex h-12 flex-1 items-center justify-center gap-1.5 rounded-control bg-navy text-[15px] font-bold text-white disabled:opacity-60 focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-navy"
          >
            {busy ? <LoaderCircle size={18} className="animate-spin" aria-hidden="true" /> : <Check size={18} strokeWidth={2.8} aria-hidden="true" className="text-lime" />}
            {t.requests.accept}
          </button>
          <a
            href={telUrl(r.customer_phone)}
            aria-label={t.requests.call.replace('{name}', r.customer_name)}
            title={t.requests.call.replace('{name}', r.customer_name)}
            className="flex size-12 shrink-0 items-center justify-center rounded-control bg-navy/10 focus-visible:outline-2 focus-visible:outline-navy"
          >
            <PhoneIcon size={20} aria-hidden="true" />
          </a>
          <button
            type="button"
            onClick={() => setRejecting(true)}
            className="h-12 shrink-0 rounded-control bg-navy/10 px-4 text-sm font-semibold focus-visible:outline-2 focus-visible:outline-navy"
          >
            {t.requests.reject}
          </button>
        </div>
      )}
    </section>
  )
}

function Stat({ value, label, tone = 'plain', to }: { value: number | null | undefined; label: string; tone?: 'plain' | 'warn'; to?: string }) {
  const body = (
    <>
      <span className={`block font-display text-[26px] leading-tight font-extrabold ${tone === 'warn' ? 'text-warn-ink' : ''}`}>
        {value === undefined ? <span className="inline-block h-7 w-8 animate-pulse rounded-control bg-mist" aria-hidden="true" /> : value === null ? '—' : <Num value={value} />}
      </span>
      <span className={`text-xs ${tone === 'warn' ? 'font-semibold text-warn-ink' : 'text-slate'}`}>{label}</span>
    </>
  )
  const cls = `block rounded-[20px] p-3 ${tone === 'warn' ? 'bg-warn-soft' : 'bg-white'}`
  return to ? (
    <Link to={to} className={`${cls} hover:ring-2 hover:ring-teal focus-visible:outline-3 focus-visible:outline-teal`}>
      {body}
    </Link>
  ) : (
    <div className={cls}>{body}</div>
  )
}

/** The renewal screen was passed: not again until the app is opened again. */
let renewalSeen = false

/** Ended subscription: the owner sees the renewal screen first, then the usual home. Nothing is locked. */
function ActiveHome({ membership, name }: { membership: Membership; name: string }) {
  const subscription = useSubscription(membership.pharmacy_id)
  const [seen, setSeen] = useState(renewalSeen)
  // Once shown, it stays until the owner leaves it (also after a code was accepted).
  const [renewing, setRenewing] = useState(false)
  const expired = subscription.state === 'ok' && subscription.data?.status === 'expired'
  if (expired && !seen && !renewing && isManagerRole(membership.role)) setRenewing(true)
  if (renewing && !seen) {
    return (
      <SubscriptionView
        membership={membership}
        onContinue={() => {
          renewalSeen = true
          setSeen(true)
          void subscription.reload()
        }}
      />
    )
  }
  return <Dashboard membership={membership} name={name} subscription={subscription.state === 'ok' ? subscription.data : null} />
}

function Dashboard({ membership, name, subscription }: { membership: Membership; name: string; subscription: MySubscription | null }) {
  const { t } = useI18n()
  const requests = useRequests()
  // Kept here: the card itself goes away once its request is answered.
  const [feedback, setFeedback] = useState<Feedback>(null)
  const owner = isManagerRole(membership.role)
  const viewer = membership.role === 'viewer'
  usePreloadFace(!viewer)
  const credit = useMayCredit(membership.pharmacy_id, membership.role === 'worker')
  const present = usePresentCount(membership.pharmacy_id)
  const alerts = useStockAlerts(membership.pharmacy_id)
  const alertCount = alerts ? alerts.low + alerts.out : alerts
  const pending =
    requests.list.state === 'ok' ? requests.list.data.filter((r) => reservationStatusAt(r, requests.now) === 'pending') : []
  const oldest = pending[pending.length - 1] // the list is newest first

  return (
    <main>
      <StatusHeader membership={membership} name={name} />
      <div className={`relative mx-auto -mt-12 grid max-w-6xl lg:mt-6 gap-4 px-4 ${viewer ? 'lg:grid-cols-1' : 'lg:grid-cols-[minmax(0,1fr)_minmax(0,1fr)]'} lg:gap-6 lg:px-8`}>
        <div className="flex min-w-0 flex-col gap-3">
          {subscription && <SubscriptionNotice s={subscription} owner={owner} />}
          {!viewer && oldest && <NewRequestCard key={oldest.id} r={oldest} waiting={pending.length} onFeedback={setFeedback} />}
          {feedback && <Alert kind={feedback.kind}>{feedback.text}</Alert>}

          {(owner || viewer) && <DueInvoicesCard pharmacyId={membership.pharmacy_id} />}

          <section aria-label={t.pro.summary.label} className="grid grid-cols-2 gap-2.5">
            <Stat value={present} label={t.proHome.present} to={owner ? '/pro/attendance' : undefined} />
            <Stat
              value={alertCount}
              label={t.proHome.lowStock}
              tone={alertCount ? 'warn' : 'plain'}
              to={alerts && alerts.low + alerts.out > 0 ? `/pro/stock?filter=${alerts.low > 0 ? 'low' : 'out'}` : '/pro/stock'}
            />
          </section>

          {(owner || membership.role === 'viewer') && <StatsCard pharmacyId={membership.pharmacy_id} />}
          <ExpiryCard pharmacyId={membership.pharmacy_id} />

          <nav aria-label={t.proHome.shortcuts} className="grid grid-cols-2 gap-2.5">
            {membership.role !== 'viewer' && (
            <Link to="/pro/sell" className="flex flex-col gap-3 rounded-[22px] bg-navy p-4 text-white hover:bg-navy-deep focus-visible:outline-3 focus-visible:outline-teal">
              <span className="flex size-11 items-center justify-center rounded-control bg-lime text-navy">
                <ScanBarcode size={22} aria-hidden="true" />
              </span>
              <span className="text-[15px] font-bold">{t.proHome.sell}</span>
            </Link>
            )}
            <Link to="/pro/stock" className="flex flex-col gap-3 rounded-[22px] bg-white p-4 hover:ring-2 hover:ring-teal focus-visible:outline-3 focus-visible:outline-teal">
              <span className="flex size-11 items-center justify-center rounded-control bg-teal-soft text-teal-dark">
                <Package size={22} aria-hidden="true" />
              </span>
              <span className="text-[15px] font-bold">{t.proNav.stock}</span>
            </Link>
          </nav>
          {/* The bottom bar of the phone is full: purchases and suppliers are reached from here. */}
          <div className="grid grid-cols-2 gap-2.5">
            {(
              [
                ['/pro/purchases', ShoppingCart, t.proNav.purchases],
                ['/pro/suppliers', Truck, t.proNav.suppliers],
                ...(credit || membership.role !== 'worker' ? ([['/pro/customers', UsersRound, t.proNav.customers]] as const) : []),
                ...(membership.role !== 'worker' ? ([['/pro/money', ArrowLeftRight, t.proNav.money]] as const) : []),
              ] as const
            ).map(([to, Icon, label]) => (
              <Link key={to} to={to} className="flex flex-col gap-3 rounded-[22px] bg-white p-4 hover:ring-2 hover:ring-teal focus-visible:outline-3 focus-visible:outline-teal">
                <span className="flex size-11 items-center justify-center rounded-control bg-teal-soft text-teal-dark">
                  <Icon size={22} aria-hidden="true" />
                </span>
                <span className="text-[15px] font-bold">{label}</span>
              </Link>
            ))}
          </div>
          <Link to="/pro/transactions" className="flex items-center gap-3 rounded-[22px] bg-white p-4 hover:ring-2 hover:ring-teal focus-visible:outline-3 focus-visible:outline-teal">
            <span className="flex size-11 shrink-0 items-center justify-center rounded-control bg-teal-soft text-teal-dark">
              <Receipt size={22} aria-hidden="true" />
            </span>
            <span className="text-[15px] font-bold">{t.proNav.transactions}</span>
          </Link>
          <Link to="/pro/cash" className="flex items-center gap-3 rounded-[22px] bg-white p-4 hover:ring-2 hover:ring-teal focus-visible:outline-3 focus-visible:outline-teal">
            <span className="flex size-11 shrink-0 items-center justify-center rounded-control bg-teal-soft text-teal-dark">
              <Wallet size={22} aria-hidden="true" />
            </span>
            <span className="text-[15px] font-bold">{t.proNav.till}</span>
          </Link>
        </div>

        {/* Computer: the requests stay in view next to the dashboard. */}
        {!viewer && (
          <section aria-labelledby="home-requests" className="hidden min-w-0 flex-col gap-3 lg:flex">
            <h2 id="home-requests" className="text-lg">
              {t.proNav.requests}
            </h2>
            <RequestsPanel requests={requests} compact />
          </section>
        )}
      </div>
    </main>
  )
}

/** Old links (/pro?tab=stock, ?filter=low…) → the pages that replaced the tabs. */
function legacyTabPath(tab: string | null, filter: string | null): string | null {
  if (tab === 'team' || tab === 'attendance' || tab === 'settings' || tab === 'requests') return `/pro/${tab}`
  if (tab === 'stock' || filter) return `/pro/stock${filter ? `?filter=${filter}` : ''}`
  return null
}

/** /pro — the pharmacist's home (design/mockups/ProHome.dc.html). */
export function ProHome() {
  const { t } = useI18n()
  const { session } = useAuth()
  const name = useDisplayName()
  const { membership, loading } = useMembership()
  const admin = useAdminStatusState()
  const [params] = useSearchParams()
  const legacy = legacyTabPath(params.get('tab'), params.get('filter'))
  if (legacy) return <Navigate to={legacy} replace />

  // A supervisor without a pharmacy never sees « create / join »: straight to the supervisor space (035).
  if (loading || (!membership && !admin.ready)) {
    return (
      <p className="flex items-center justify-center gap-2 p-10 text-slate">
        <LoaderCircle size={18} aria-hidden="true" className="motion-safe:animate-spin" />
        {t.common.loading}
      </p>
    )
  }
  if (!membership) {
    if (admin.status?.is_admin) return <Navigate to="/admin" replace />
    // The choice was made at sign-up: straight to the next step (the other one stays one link away).
    const { role, joinCode } = signupInfo(session)
    if (role === 'owner') return <Navigate to="/pro/create" replace />
    if (role === 'worker') return <Navigate to={joinCode ? `/pro/join?code=${encodeURIComponent(joinCode)}` : '/pro/join'} replace />
    return <Onboarding name={name} />
  }
  if (membership.status === 'pending') return <Pending membership={membership} name={name} />
  return <ActiveHome membership={membership} name={name} />
}
