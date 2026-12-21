import { useEffect, useRef } from 'react'
import { CalendarCheck, Check, ChevronLeft, ChevronRight, CircleX, Clock, LoaderCircle, Search, type LucideIcon } from 'lucide-react'
import { Link } from 'react-router'
import { MinutesLeft } from '../../citizen/reserve/MinutesLeft'
import { PendingReservations } from '../../citizen/reserve/PendingReservations'
import { usePendingReservations } from '../../hooks/usePendingReservations'
import { Ltr, TimeOfDay } from '../../components/Numbers'
import { Plural } from '../../components/Template'
import { Card } from '../../components/ui/Card'
import { IconButton } from '../../components/ui/IconButton'
import { getMyReservations, isActiveReservation, reservationStatusAt, subscribeMyReservations, type Reservation, type ReservationStatus } from '../../data'
import { useLiveQuery } from '../../hooks/useLiveQuery'
import { useNow } from '../../hooks/useNow'
import { useOnline } from '../../hooks/useOnline'
import { useBack } from '../../hooks/useBack'
import { useI18n } from '../../i18n/context'

// A status is a word + an icon, never color alone.
const STATUS_LOOK: Record<ReservationStatus, { icon: LucideIcon; className: string }> = {
  pending: { icon: Clock, className: 'bg-warn-soft text-warn-ink' },
  accepted: { icon: Check, className: 'bg-lime text-navy' },
  collected: { icon: Check, className: 'bg-teal-soft text-teal-dark' },
  rejected: { icon: CircleX, className: 'bg-danger-soft text-danger' },
  cancelled: { icon: CircleX, className: 'bg-mist text-slate' },
  expired: { icon: Clock, className: 'bg-mist text-slate' },
}

function StatusPill({ status }: { status: ReservationStatus }) {
  const { t } = useI18n()
  const { icon: Icon, className } = STATUS_LOOK[status]
  return (
    <span className={`inline-flex shrink-0 items-center gap-1.5 rounded-[10px] px-2.5 py-1.5 text-xs font-semibold ${className}`}>
      <Icon size={14} strokeWidth={2.6} aria-hidden="true" />
      {t.tracking.short[status]}
    </span>
  )
}

function BookingCard({ r, now }: { r: Reservation; now: number }) {
  const { t } = useI18n()
  const status = reservationStatusAt(r, now)
  const active = isActiveReservation(status)
  return (
    <Card className="relative focus-within:outline-2 focus-within:outline-teal">
      <div className="flex items-start justify-between gap-3">
        <div className="min-w-0">
          <Link to={`/r/${r.id}`} className="block truncate text-base font-semibold outline-none after:absolute after:inset-0 after:rounded-card after:content-['']">
            <bdi dir="ltr">{r.medicine.name}</bdi>
          </Link>
          <p className="mt-0.5 truncate text-xs text-slate">
            <bdi>{r.pharmacy.name}</bdi> · <Plural n={r.quantity} forms={t.tracking.boxes} />
          </p>
        </div>
        <StatusPill status={status} />
      </div>
      <div className="mt-3 flex items-center justify-between gap-3 text-xs text-slate">
        <span className="font-display text-base font-extrabold tracking-[2px] text-navy">
          <Ltr>{r.code}</Ltr>
        </span>
        {active && r.expires_at ? (
          <span className="font-semibold text-teal-dark">
            <MinutesLeft iso={r.expires_at} now={now} />
          </span>
        ) : (
          <TimeOfDay iso={r.created_at} />
        )}
      </div>
    </Card>
  )
}

/** /r — the reservations made on this device («حجوزاتي»), live. */
export function BookingsPage() {
  const { t, dir } = useI18n()
  const now = useNow(15_000)
  const BackIcon = dir === 'rtl' ? ChevronRight : ChevronLeft
  const goBack = useBack('/')
  const list = useLiveQuery('mine', getMyReservations, subscribeMyReservations)
  const rows = list.state === 'ok' ? list.data : null
  const online = useOnline()
  const pending = usePendingReservations()
  // A request of the queue was sent (it left the queue): read the list again to show it.
  const pendingCount = useRef<number | null>(null)
  const { reload } = list
  useEffect(() => {
    if (pending === null) return
    if (pendingCount.current !== null && pending.length < pendingCount.current) void reload()
    pendingCount.current = pending.length
  }, [pending, reload])
  const hasPending = (pending?.length ?? 0) > 0
  const active = rows?.filter((r) => isActiveReservation(reservationStatusAt(r, now))) ?? []
  const past = rows?.filter((r) => !isActiveReservation(reservationStatusAt(r, now))) ?? []

  return (
    <div className="min-h-dvh bg-mist font-ui text-navy">
      <main className="mx-auto w-full max-w-[480px] px-4 pb-12 md:pt-6">
        <header className="flex items-center gap-3 pt-4.5">
          <IconButton variant="surface" icon={BackIcon} label={t.bookings.back} onClick={goBack} />
          <h1 className="font-display text-xl font-extrabold">{t.bookings.title}</h1>
        </header>

        {list.state === 'loading' && (
          <p role="status" className="mt-6 inline-flex items-center gap-2 text-sm text-slate">
            <LoaderCircle size={16} className="animate-spin" aria-hidden="true" />
            {t.common.loading}
          </p>
        )}
        <PendingReservations list={pending ?? []} />

        {list.state === 'error' &&
          (online ? (
            <p className="mt-6 rounded-card bg-white p-4 text-sm font-medium text-danger">{t.bookings.loadError}</p>
          ) : (
            <p className="mt-6 rounded-card bg-white p-4 text-sm font-medium">{t.offline.bookingsOffline}</p>
          ))}

        {rows && rows.length === 0 && !hasPending && (
          <Card className="mt-6 flex flex-col items-center gap-3 px-6 py-8 text-center">
            <span className="flex size-16 items-center justify-center rounded-[20px] bg-mist text-navy">
              <CalendarCheck size={30} aria-hidden="true" />
            </span>
            <h2 className="font-display text-lg font-extrabold">{t.bookings.emptyTitle}</h2>
            <p className="text-sm text-slate">{t.bookings.emptyText}</p>
            <Link
              to="/"
              className="mt-2 inline-flex h-11 items-center gap-1.5 rounded-control bg-lime px-4 text-sm font-bold text-navy focus-visible:outline-2 focus-visible:outline-teal"
            >
              <Search size={18} aria-hidden="true" />
              {t.bookings.search}
            </Link>
          </Card>
        )}

        {active.length > 0 && (
          <section className="mt-6" aria-labelledby="bookings-active">
            <h2 id="bookings-active" className="mb-2.5 font-display text-lg font-extrabold">
              {t.bookings.active}
            </h2>
            <ul className="flex flex-col gap-2.5" aria-live="polite">
              {active.map((r) => (
                <li key={r.id}>
                  <BookingCard r={r} now={now} />
                </li>
              ))}
            </ul>
          </section>
        )}

        {past.length > 0 && (
          <section className="mt-6" aria-labelledby="bookings-past">
            <h2 id="bookings-past" className="mb-2.5 font-display text-lg font-extrabold">
              {t.bookings.past}
            </h2>
            <ul className="flex flex-col gap-2.5">
              {past.map((r) => (
                <li key={r.id}>
                  <BookingCard r={r} now={now} />
                </li>
              ))}
            </ul>
          </section>
        )}

        {rows && rows.length > 0 && <p className="mt-6 text-center text-xs text-slate">{t.bookings.deviceNote}</p>}
      </main>
    </div>
  )
}
