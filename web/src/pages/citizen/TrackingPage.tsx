import { useEffect, useRef, useState, type ReactNode } from 'react'
import { Check, ChevronLeft, ChevronRight, CircleX, ListChecks, LoaderCircle, Navigation, Phone as PhoneIcon, Pill, Search, Store } from 'lucide-react'
import { Link, useParams } from 'react-router'
import { HolderLine } from '../../citizen/HolderLine'
import { MinutesLeft } from '../../citizen/reserve/MinutesLeft'
import { Ltr, TimeOfDay } from '../../components/Numbers'
import { PushPrompt } from '../../components/PushPrompt'
import { Plural, Template } from '../../components/Template'
import { BottomSheet } from '../../components/ui/BottomSheet'
import { Button, ButtonLink } from '../../components/ui/Button'
import { Card } from '../../components/ui/Card'
import { IconButton } from '../../components/ui/IconButton'
import { cancelReservation, getReservation, reservationStatusAt, subscribeReservation, type Reservation, type ReservationStatus } from '../../data'
import { useLiveQuery } from '../../hooks/useLiveQuery'
import { useNow } from '../../hooks/useNow'
import { useBack } from '../../hooks/useBack'
import { Breadcrumb } from '../../components/Breadcrumb'
import { useI18n } from '../../i18n/context'
import { playChime } from '../../lib/chime'
import { directionsUrl, telUrl } from '../../lib/links'
import { isQuartier } from '../../lib/quartiers'
import { reservationErrorMessage } from '../../lib/reservationErrors'

type StepState = 'done' | 'current' | 'todo'

function Step({ state, label, time, last = false }: { state: StepState; label: string; time?: string | null; last?: boolean }) {
  return (
    <li className="flex gap-3">
      <div className="flex flex-col items-center" aria-hidden="true">
        {state === 'done' ? (
          <span className="flex size-7 items-center justify-center rounded-full bg-teal text-white">
            <Check size={16} strokeWidth={3} />
          </span>
        ) : state === 'current' ? (
          <span className="flex size-7 items-center justify-center rounded-full border-3 border-navy bg-lime">
            <span className="size-2 rounded-full bg-navy" />
          </span>
        ) : (
          <span className="block size-7 rounded-full border-3 border-edge" />
        )}
        {!last && <span className={`w-0.75 flex-1 ${state === 'done' ? 'bg-teal' : 'bg-edge'}`} />}
      </div>
      <div className={`min-w-0 flex-1 ${last ? '' : 'pb-4'} pt-1`}>
        <p className={`text-sm ${state === 'todo' ? 'font-medium text-slate' : 'font-semibold'}`}>{label}</p>
        {time && (
          <p className="text-xs text-slate">
            <TimeOfDay iso={time} />
          </p>
        )}
      </div>
    </li>
  )
}

function Timeline({ r, status }: { r: Reservation; status: ReservationStatus }) {
  const { t } = useI18n()
  const s = t.tracking.steps
  const accepted = status === 'accepted' || status === 'collected'
  return (
    <Card className="mx-4 mt-3.5">
      <ol aria-label={t.tracking.title}>
        <Step state="done" label={s.sent} time={r.created_at} />
        <Step state={accepted ? 'done' : 'current'} label={s.confirmed} time={r.accepted_at} />
        <Step state={status === 'collected' ? 'done' : accepted ? 'current' : 'todo'} label={s.ready} />
        <Step state={status === 'collected' ? 'done' : 'todo'} label={s.collected} time={r.collected_at} last />
      </ol>
    </Card>
  )
}

/** Navy card: status, code to show at the counter, time left. */
function CodeCard({ r, status, now }: { r: Reservation; status: ReservationStatus; now: number }) {
  const { t } = useI18n()
  const active = status === 'pending' || status === 'accepted'
  let message: ReactNode = null
  if (status === 'rejected') message = r.reject_reason ? <Template text={t.tracking.reason} values={{ reason: <bdi>{r.reject_reason}</bdi> }} /> : null
  else if (status === 'expired') message = r.accepted_at ? t.tracking.expiredAccepted : t.tracking.expiredPending
  else if (status === 'cancelled') message = t.tracking.cancelledText
  else if (status === 'collected') message = t.tracking.collectedText
  else if (status === 'pending') message = t.tracking.pendingText

  return (
    <section aria-live="polite" className="relative mx-4 mt-4 overflow-hidden rounded-[28px] bg-navy p-5 text-white">
      <span aria-hidden="true" className="absolute -bottom-27.5 -left-15 size-50 rounded-full bg-teal opacity-35" />
      <p className="relative flex items-center gap-2">
        {active ? (
          <span aria-hidden="true" className={`size-2.5 rounded-full bg-lime shadow-[0_0_0_5px_rgba(227,243,74,.25)] ${status === 'pending' ? 'motion-safe:animate-pulse' : ''}`} />
        ) : status === 'collected' ? (
          <Check size={18} strokeWidth={3} aria-hidden="true" className="text-lime" />
        ) : (
          <CircleX size={18} aria-hidden="true" className="text-on-navy" />
        )}
        <span className={`text-sm font-semibold ${active || status === 'collected' ? 'text-lime' : 'text-white'}`}>{t.tracking.status[status]}</span>
      </p>

      {r.returned_at && (
        <p className="relative mt-2 text-sm font-bold text-lime">{t.returns.returned}</p>
      )}

      {status !== 'cancelled' && status !== 'rejected' && (
        <>
          <p className="relative mt-3.5 text-[13px] text-on-navy">{active ? t.tracking.showCode : t.tracking.codeLabel}</p>
          <p className={`relative font-display text-[46px] leading-tight font-extrabold tracking-[4px] ${active ? '' : 'opacity-50'}`}>
            <Ltr>{r.code}</Ltr>
          </p>
        </>
      )}

      {active && r.expires_at && (
        <div className="relative mt-3.5 flex items-center justify-between gap-2.5 rounded-2xl bg-white/10 px-3.5 py-3">
          <span className="text-[13px]">{status === 'accepted' ? t.tracking.holdFor : t.tracking.answerWithin}</span>
          <span className="font-display text-xl font-extrabold text-lime">
            <MinutesLeft iso={r.expires_at} now={now} />
          </span>
        </div>
      )}

      {message && <p className="relative mt-3.5 text-sm text-on-navy">{message}</p>}
    </section>
  )
}

function CancelSheet({ open, onClose, id }: { open: boolean; onClose: () => void; id: string }) {
  const { t } = useI18n()
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<string | null>(null)
  const confirm = async () => {
    setBusy(true)
    setError(null)
    try {
      await cancelReservation(id)
      onClose() // the page updates through Realtime
    } catch (e) {
      setError(reservationErrorMessage(e, t))
    } finally {
      setBusy(false)
    }
  }
  return (
    <BottomSheet open={open} onClose={onClose} title={t.tracking.cancelTitle}>
      <p className="text-[15px]">{t.tracking.cancelText}</p>
      {error && (
        <p role="alert" className="mt-3 text-sm font-medium text-danger">
          {error}
        </p>
      )}
      <div className="mt-5 flex flex-col gap-2">
        <Button size="lg" variant="dark" fullWidth onClick={onClose}>
          {t.tracking.cancelNo}
        </Button>
        <Button variant="danger" fullWidth loading={busy} onClick={confirm}>
          {t.tracking.cancelYes}
        </Button>
      </div>
    </BottomSheet>
  )
}

function Tracking({ r }: { r: Reservation }) {
  const { t } = useI18n()
  const now = useNow(10_000)
  const status = reservationStatusAt(r, now)
  const [cancelOpen, setCancelOpen] = useState(false)
  const active = status === 'pending' || status === 'accepted'
  const directions = directionsUrl(r.pharmacy)
  const medicineLabel = r.medicine.form ? `${r.medicine.name} · ${r.medicine.form}` : r.medicine.name

  // The pharmacy accepted while the page was open: sound + vibration.
  const previous = useRef(status)
  useEffect(() => {
    if (previous.current === 'pending' && status === 'accepted') playChime()
    previous.current = status
  }, [status])

  return (
    <>
      <CodeCard r={r} status={status} now={now} />

      <Card className="mx-4 mt-3.5 flex items-center gap-3">
        <span className="flex size-12 shrink-0 items-center justify-center rounded-2xl bg-teal-soft text-teal-dark">
          <Pill size={22} aria-hidden="true" />
        </span>
        <div className="min-w-0 flex-1">
          <p className="text-[15px] font-semibold">
            <bdi dir="ltr">{medicineLabel}</bdi>
            <span className="text-slate"> · </span>
            <Plural n={r.quantity} forms={t.tracking.boxes} />
          </p>
          {r.medicine.holder && <HolderLine holder={r.medicine.holder} className="mt-1 text-slate" />}
        </div>
      </Card>

      {(active || status === 'collected') && <Timeline r={r} status={status} />}

      <div className="mx-4 mt-3.5 flex items-center gap-3 rounded-[24px] bg-white p-3.5">
        <Link
          to={`/p/${r.pharmacy.id}?m=${r.medicine.id}`}
          className="flex min-w-0 flex-1 items-center gap-3 rounded-control focus-visible:outline-2 focus-visible:outline-teal"
        >
          <span className="flex size-11 shrink-0 items-center justify-center rounded-[14px] bg-mist text-navy">
            <Store size={20} aria-hidden="true" />
          </span>
          <span className="min-w-0 flex-1">
            <bdi className="block truncate font-bold">{r.pharmacy.name}</bdi>
            {isQuartier(r.pharmacy.quartier) && <span className="block text-xs text-slate">{t.quartiers[r.pharmacy.quartier]}</span>}
          </span>
        </Link>
        {r.pharmacy.phone && active && (
          <a
            href={telUrl(r.pharmacy.phone)}
            aria-label={t.tracking.call}
            title={t.tracking.call}
            className="flex size-11 shrink-0 items-center justify-center rounded-[14px] bg-teal-soft text-teal-dark focus-visible:outline-2 focus-visible:outline-teal"
          >
            <PhoneIcon size={20} aria-hidden="true" />
          </a>
        )}
      </div>

      <div className="fixed inset-x-0 bottom-0 z-30">
        <div className="mx-auto flex max-w-[480px] flex-col gap-1 rounded-t-[28px] bg-white px-4 pt-3.5 pb-[calc(14px+env(safe-area-inset-bottom))] shadow-sheet">
          {active ? (
            <>
              {directions && (
                <ButtonLink href={directions} target="_blank" rel="noreferrer" size="lg" icon={Navigation} fullWidth>
                  {t.tracking.directions}
                </ButtonLink>
              )}
              <Button variant="danger" fullWidth onClick={() => setCancelOpen(true)}>
                {t.tracking.cancel}
              </Button>
            </>
          ) : (
            <Link
              to={`/m/${r.medicine.id}`}
              className="inline-flex h-14 w-full items-center justify-center gap-2 rounded-button bg-lime font-display text-[17px] font-extrabold text-navy hover:brightness-95 focus-visible:outline-3 focus-visible:outline-offset-2 focus-visible:outline-teal"
            >
              <Search size={20} strokeWidth={2.2} aria-hidden="true" />
              {t.tracking.searchOther}
            </Link>
          )}
        </div>
      </div>

      <CancelSheet open={cancelOpen} onClose={() => setCancelOpen(false)} id={r.id} />
    </>
  )
}

/** /r/:id — one reservation, live (design/mockups/Tracking.dc.html). */
export function TrackingPage() {
  const { t, dir } = useI18n()
  const { id = '' } = useParams()
  const BackIcon = dir === 'rtl' ? ChevronRight : ChevronLeft
  const goBack = useBack('/r')
  const reservation = useLiveQuery(id, () => getReservation(id), (cb) => subscribeReservation(id, cb))

  return (
    <div className="min-h-dvh bg-mist font-ui text-navy">
      <main className="mx-auto w-full max-w-[480px] pb-44 md:pt-6">
        <div className="px-4">
          <Breadcrumb trail={[{ label: t.home.navHome, to: '/' }, { label: t.home.navBookings, to: '/r' }]} current={t.tracking.title} />
        </div>
        <header className="flex items-center justify-between gap-3 px-4 pt-4.5">
          <IconButton variant="surface" icon={BackIcon} label={t.tracking.back} onClick={goBack} />
          <h1 className="font-display text-lg font-extrabold">{t.tracking.title}</h1>
          <Link
            to="/r"
            aria-label={t.tracking.myBookings}
            title={t.tracking.myBookings}
            className="flex size-11 items-center justify-center rounded-[14px] bg-white text-navy focus-visible:outline-2 focus-visible:outline-teal"
          >
            <ListChecks size={20} aria-hidden="true" />
          </Link>
        </header>

        {reservation.state === 'loading' && (
          <p role="status" className="m-4 inline-flex items-center gap-2 text-sm text-slate">
            <LoaderCircle size={16} className="animate-spin" aria-hidden="true" />
            {t.common.loading}
          </p>
        )}
        {reservation.state === 'error' && <p className="m-4 rounded-card bg-white p-4 text-sm font-medium text-danger">{t.tracking.loadError}</p>}
        {reservation.state === 'ok' && reservation.data === null && (
          <div className="m-4 flex flex-col items-start gap-2 rounded-card bg-white p-4">
            <p>{t.tracking.notFound}</p>
            <Link to="/" className="text-sm font-semibold text-teal-dark underline underline-offset-2">
              {t.common.backHome}
            </Link>
          </div>
        )}
        {reservation.state === 'ok' && reservation.data && (
          <>
            {reservation.data.status === 'pending' && <PushPrompt text={t.push.citizenText} className="mx-4 mt-4" />}
            <Tracking r={reservation.data} />
          </>
        )}
      </main>
    </div>
  )
}
