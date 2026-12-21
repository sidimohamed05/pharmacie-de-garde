import { BarChart3, ChevronLeft, ChevronRight } from 'lucide-react'
import { Link } from 'react-router'
import { Price } from '../../components/Numbers'
import { getPharmacyStats, subscribeStock } from '../../data'
import { useLiveQuery } from '../../hooks/useLiveQuery'
import { useI18n } from '../../i18n/context'
import { nouakchottToday } from '../../lib/days'
import { Delta } from './Delta'

/** /pro, owner: today's revenue and the arrow against yesterday. Opens /pro/stats. Live on every sale. */
export function StatsCard({ pharmacyId }: { pharmacyId: string }) {
  const { t, dir } = useI18n()
  const today = nouakchottToday()
  const q = useLiveQuery(`stats-today-${pharmacyId}-${today}`, () => getPharmacyStats(pharmacyId, today, today), (cb) => subscribeStock(pharmacyId, cb))
  const Chevron = dir === 'rtl' ? ChevronLeft : ChevronRight
  const data = q.state === 'ok' ? q.data : null
  return (
    <Link
      to="/pro/stats"
      className="flex items-center gap-3 rounded-[22px] bg-white p-4 hover:ring-2 hover:ring-teal focus-visible:outline-3 focus-visible:outline-teal"
    >
      <span className="flex size-11 shrink-0 items-center justify-center rounded-control bg-lime text-navy">
        <BarChart3 size={22} aria-hidden="true" />
      </span>
      <span className="flex min-w-0 flex-1 flex-col">
        <span className="text-xs text-slate">
          {t.stats.title} · {t.stats.todayRevenue}
        </span>
        <span className="font-display text-[22px] leading-tight font-extrabold">
          {data ? <Price value={data.totals.revenue} /> : q.state === 'error' ? '—' : <span className="inline-block h-6 w-24 animate-pulse rounded-control bg-mist" aria-hidden="true" />}
        </span>
        {data && <Delta now={data.totals.revenue} before={data.previous.revenue} against={t.stats.againstYesterday} />}
      </span>
      <Chevron size={18} aria-hidden="true" className="shrink-0 text-slate" />
    </Link>
  )
}
