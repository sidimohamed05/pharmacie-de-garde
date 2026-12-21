import { CircleAlert, CloudUpload, Phone as PhoneIcon } from 'lucide-react'
import { Ago } from '../../components/Numbers'
import { Plural, Template } from '../../components/Template'
import { Button, ButtonLink } from '../../components/ui/Button'
import { Card } from '../../components/ui/Card'
import {
  confirmPendingReservation,
  DataError,
  discardPendingReservation,
  needsConfirmation,
  type PendingReservation,
} from '../../data'
import { useNow } from '../../hooks/useNow'
import { useI18n } from '../../i18n/context'
import { telUrl } from '../../lib/links'
import { reservationErrorMessage } from '../../lib/reservationErrors'

function PendingCard({ p, now }: { p: PendingReservation; now: number }) {
  const { t } = useI18n()
  const ask = needsConfirmation(p, now)
  const failed = p.state === 'failed'
  return (
    <Card className="flex flex-col gap-3">
      <div className="flex items-start justify-between gap-3">
        <div className="min-w-0">
          <bdi dir="ltr" className="block truncate text-base font-semibold">
            {p.medicine.form ? `${p.medicine.name} · ${p.medicine.form}` : p.medicine.name}
          </bdi>
          <p className="mt-0.5 truncate text-xs text-slate">
            <bdi>{p.pharmacy.name}</bdi> · <Plural n={p.input.quantity} forms={t.tracking.boxes} />
          </p>
        </div>
        <span
          className={`inline-flex shrink-0 items-center gap-1.5 rounded-[10px] px-2.5 py-1.5 text-xs font-semibold ${failed ? 'bg-danger-soft text-danger' : 'bg-warn-soft text-warn-ink'}`}
        >
          {failed ? <CircleAlert size={14} strokeWidth={2.6} aria-hidden="true" /> : <CloudUpload size={14} strokeWidth={2.6} aria-hidden="true" />}
          {failed ? t.tracking.short.rejected : t.offline.pendingBadge}
        </span>
      </div>

      {failed ? (
        <p role="alert" className="text-sm text-danger">
          {t.offline.failed} {reservationErrorMessage(new DataError(p.error === 'unknown' || !p.error ? 'unknown' : p.error), t)}
        </p>
      ) : ask ? (
        <p className="text-sm font-medium">
          <Template text={t.offline.oldQuestion} values={{ ago: <Ago at={p.createdAt} /> }} />
        </p>
      ) : (
        <p className="text-sm text-slate">
          {t.offline.queued} · <Template text={t.offline.savedAgo} values={{ ago: <Ago at={p.createdAt} /> }} />
        </p>
      )}

      {!failed && <p className="text-xs font-semibold text-navy">{t.offline.urgent}</p>}
      <div className="flex flex-wrap gap-2">
        {p.pharmacy.phone && (
          <ButtonLink variant="dark" icon={PhoneIcon} href={telUrl(p.pharmacy.phone)} className="flex-1">
            {t.offline.call}
          </ButtonLink>
        )}
        {ask && (
          <Button variant="primary" className="flex-1" onClick={() => void confirmPendingReservation(p.key)}>
            {t.offline.sendNow}
          </Button>
        )}
        <Button variant="ghost" onClick={() => void discardPendingReservation(p.key)}>
          {t.offline.discard}
        </Button>
      </div>
    </Card>
  )
}

/** « Not sent yet » section of /r: requests saved without a connection. Nothing when empty. */
export function PendingReservations({ list }: { list: PendingReservation[] }) {
  const { t } = useI18n()
  const now = useNow(30_000)
  if (list.length === 0) return null
  return (
    <section className="mt-6" aria-labelledby="bookings-pending">
      <h2 id="bookings-pending" className="mb-2.5 font-display text-lg font-extrabold">
        {t.offline.pendingTitle}
      </h2>
      <ul className="flex flex-col gap-2.5" aria-live="polite">
        {list.map((p) => (
          <li key={p.key}>
            <PendingCard p={p} now={now} />
          </li>
        ))}
      </ul>
    </section>
  )
}
