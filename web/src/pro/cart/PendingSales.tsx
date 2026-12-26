import { CircleAlert, Clock, RotateCcw, Trash2 } from 'lucide-react'
import { useEffect, useState } from 'react'
import { Button } from '../../components/Form'
import { Ago, Num, Price } from '../../components/Numbers'
import { discardSale, flushSales, getPendingSales, retrySale, subscribeSales, type PendingSale } from '../../data'
import { useI18n } from '../../i18n/context'
import { proErrorMessage } from '../errors'

/** Sales made without a connection and not recorded yet. `onSent`: the stock changed. */
export function PendingSales({ pharmacyId, onSent }: { pharmacyId: string; onSent: () => void }) {
  const { t } = useI18n()
  const tc = t.cart
  const [list, setList] = useState<PendingSale[]>([])

  useEffect(() => {
    let active = true
    let count = 0
    const load = () =>
      void getPendingSales(pharmacyId).then((next) => {
        if (!active) return
        if (next.length < count) onSent()
        count = next.length
        setList(next)
      })
    load()
    const stop = subscribeSales(load)
    void flushSales()
    return () => {
      active = false
      stop()
    }
  }, [pharmacyId, onSent])

  if (list.length === 0) return null
  return (
    <section className="flex flex-col gap-2 rounded-card bg-warn-soft p-3">
      <h2 className="font-bold">
        {tc.pending} (<Num value={list.length} />)
      </h2>
      <ul className="flex flex-col gap-2">
        {list.map((p) => (
          <li key={p.sale.key} className="flex flex-col gap-1 rounded-control bg-white p-3">
            <p className="flex flex-wrap items-center justify-between gap-2">
              <span className="text-lg font-extrabold">
                <Price value={p.total} />
              </span>
              <span className={`inline-flex items-center gap-1 text-sm font-semibold ${p.state === 'failed' ? 'text-danger' : 'text-warn-ink'}`}>
                {p.state === 'failed' ? <CircleAlert size={16} aria-hidden="true" /> : <Clock size={16} aria-hidden="true" />}
                {p.state === 'failed' ? tc.failed : tc.waiting}
              </span>
            </p>
            <p className="text-sm text-slate">
              <Ago at={p.soldAt} /> ·{' '}
              <bdi dir="ltr">{p.lines.map((l) => `${l.quantity} × ${l.name}`).join(', ')}</bdi>
            </p>
            {p.state === 'failed' && (
              <>
                <p className="text-sm font-medium text-danger">{proErrorMessage({ message: p.error }, t)}</p>
                <div className="flex flex-wrap gap-2">
                  <Button type="button" variant="secondary" onClick={() => void retrySale(p.sale.key)}>
                    <RotateCcw size={16} aria-hidden="true" />
                    {tc.retry}
                  </Button>
                  <Button type="button" variant="secondary" onClick={() => window.confirm(tc.discardConfirm) && void discardSale(p.sale.key)}>
                    <Trash2 size={16} aria-hidden="true" />
                    {tc.discard}
                  </Button>
                </div>
              </>
            )}
          </li>
        ))}
      </ul>
    </section>
  )
}
