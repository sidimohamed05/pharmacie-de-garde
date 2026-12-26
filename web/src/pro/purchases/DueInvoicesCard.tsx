import { CalendarClock } from 'lucide-react'
import { useEffect, useState } from 'react'
import { Link } from 'react-router'
import { DateText, Price } from '../../components/Numbers'
import { Plural } from '../../components/Template'
import { getPurchaseAlerts, type PurchaseAlerts } from '../../data'
import { useI18n } from '../../i18n/context'
import { nouakchottToday } from '../../lib/days'

/** /pro, owner / co-owner / viewer: supplier invoices already due or due within 7 days. Nothing when there is none. */
export function DueInvoicesCard({ pharmacyId }: { pharmacyId: string }) {
  const { t } = useI18n()
  const tp = t.purchases
  const [data, setData] = useState<PurchaseAlerts | null>(null)
  useEffect(() => {
    let active = true
    setData(null)
    getPurchaseAlerts(pharmacyId)
      .then((d) => active && setData(d))
      .catch(() => undefined) // logged by the data layer; also before 057 is pasted
    return () => {
      active = false
    }
  }, [pharmacyId])
  if (!data || data.count === 0) return null
  const today = nouakchottToday()
  return (
    <section aria-label={tp.dueTitle} className="flex flex-col gap-2 rounded-[22px] bg-warn-soft p-4">
      <p className="flex flex-wrap items-center justify-between gap-2 font-bold">
        <span className="inline-flex items-center gap-2">
          <CalendarClock size={20} aria-hidden="true" className="text-warn-ink" />
          {tp.dueTitle}
        </span>
        <Price value={data.total} />
      </p>
      <p className="text-sm">
        <Plural n={data.count} forms={tp.dueCount} />
      </p>
      <ul className="divide-y divide-navy/10">
        {data.items.map((i) => (
          <li key={i.id}>
            <Link to={`/pro/purchases/${i.id}`} className="flex min-h-11 items-center justify-between gap-3 py-1.5 text-sm">
              <span className="min-w-0">
                <bdi className="block font-semibold break-words">{i.supplier}</bdi>
                <span className={i.due_date < today ? 'font-bold text-danger' : 'text-slate'}>
                  {i.due_date < today ? tp.overdue : tp.dueDate}: <DateText day={i.due_date} />
                </span>
              </span>
              <span className="shrink-0 font-bold">
                <Price value={i.outstanding} />
              </span>
            </Link>
          </li>
        ))}
      </ul>
    </section>
  )
}
