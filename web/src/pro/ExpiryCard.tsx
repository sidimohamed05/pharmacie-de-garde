import { CalendarClock, ChevronLeft, ChevronRight } from 'lucide-react'
import { Link } from 'react-router'
import { Num } from '../components/Numbers'
import { Template } from '../components/Template'
import { getExpiringBatches, subscribeStock } from '../data'
import { useLiveQuery } from '../hooks/useLiveQuery'
import { useI18n } from '../i18n/context'

/** /pro: how many batches are expired / expiring within 3 months. Opens /pro/expiry. */
export function ExpiryCard({ pharmacyId }: { pharmacyId: string }) {
  const { t, dir } = useI18n()
  const q = useLiveQuery(`expiry-card-${pharmacyId}`, () => getExpiringBatches(pharmacyId), (cb) => subscribeStock(pharmacyId, cb))
  const Chevron = dir === 'rtl' ? ChevronLeft : ChevronRight
  const data = q.state === 'ok' ? q.data : null
  const expired = data ? data.filter((b) => b.state === 'expired').length : 0
  const soon = data ? data.length - expired : 0
  return (
    <Link to="/pro/expiry" className="flex items-center gap-3 rounded-[22px] bg-white p-4 hover:ring-2 hover:ring-teal focus-visible:outline-3 focus-visible:outline-teal">
      <span className="flex size-11 shrink-0 items-center justify-center rounded-control bg-lime text-navy">
        <CalendarClock size={22} aria-hidden="true" />
      </span>
      <span className="flex min-w-0 flex-1 flex-col text-sm">
        <span className="font-display text-base font-extrabold">{t.expiry.pageTitle}</span>
        {data && expired === 0 && soon === 0 && <span className="text-slate">{t.expiry.cardNone}</span>}
        {expired > 0 && <span className="font-medium text-danger"><Template text={t.expiry.cardExpired} values={{ n: <Num value={expired} /> }} /></span>}
        {soon > 0 && <span className="font-medium text-warn-ink"><Template text={t.expiry.cardSoon} values={{ n: <Num value={soon} /> }} /></span>}
      </span>
      <Chevron size={18} aria-hidden="true" className="shrink-0 text-slate" />
    </Link>
  )
}
