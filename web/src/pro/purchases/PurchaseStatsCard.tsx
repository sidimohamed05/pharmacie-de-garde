import { ShoppingCart } from 'lucide-react'
import { useEffect, useState } from 'react'
import { Link } from 'react-router'
import { Num, Price } from '../../components/Numbers'
import { Plural } from '../../components/Template'
import { getPurchaseStats, type PurchaseStats } from '../../data'
import { useI18n } from '../../i18n/context'

/** /pro/stats: purchases of the period, the stock at purchase price, what is owed, the biggest suppliers. */
export function PurchaseStatsCard({ pharmacyId, from, to }: { pharmacyId: string; from: string; to: string }) {
  const { t } = useI18n()
  const tp = t.purchases
  const [data, setData] = useState<PurchaseStats | null>(null)
  useEffect(() => {
    let active = true
    setData(null)
    getPurchaseStats(pharmacyId, from, to)
      .then((d) => active && setData(d))
      .catch(() => undefined) // logged by the data layer; also before 057 is pasted
    return () => {
      active = false
    }
  }, [pharmacyId, from, to])
  if (!data) return null
  const figure = (label: string, value: number) => (
    <p className="rounded-control border border-edge p-3">
      <span className="block text-sm text-slate">{label}</span>
      <span className="font-display text-xl font-extrabold">
        <Price value={value} />
      </span>
    </p>
  )
  return (
    <section aria-label={tp.title} className="flex flex-col gap-3 rounded-card bg-white p-4">
      <h2 className="flex items-center gap-2 text-lg font-bold">
        <ShoppingCart size={20} aria-hidden="true" />
        {tp.title}
      </h2>
      <div className="grid grid-cols-2 gap-2.5">
        {figure(tp.periodPurchases, data.purchases)}
        {figure(tp.stockValue, data.stock_value)}
        {figure(tp.totalDebt, data.debt)}
        {figure(tp.periodPaid, data.paid)}
      </div>
      <p className="text-sm text-slate">
        <Plural n={data.invoices} forms={tp.invoices} />
        {data.returns > 0 && (
          <>
            {' · '}
            {tp.returns}: <Price value={data.returns} />
          </>
        )}
      </p>
      {data.unpriced_boxes > 0 && (
        <p className="text-sm text-warn-ink">
          <Plural n={data.unpriced_boxes} forms={tp.unpricedBoxes} />
        </p>
      )}
      {data.top_suppliers.length > 0 && (
        <>
          <h3 className="font-bold">{tp.topSuppliers}</h3>
          <ol className="divide-y divide-edge">
            {data.top_suppliers.map((s, i) => (
              <li key={s.name} className="flex justify-between gap-3 py-2 text-sm">
                <span className="min-w-0">
                  <Num value={i + 1} />. <bdi className="break-words">{s.name}</bdi>
                </span>
                <span className="shrink-0 font-bold">
                  <Price value={s.total} />
                </span>
              </li>
            ))}
          </ol>
        </>
      )}
      <Link to="/pro/purchases" className="self-start font-semibold text-teal-dark underline">
        {tp.title}
      </Link>
    </section>
  )
}
