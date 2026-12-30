import { History, TriangleAlert } from 'lucide-react'
import { useState } from 'react'
import { AmountEcho } from '../../components/AmountEcho'
import { Alert, Button, Form, TextField } from '../../components/Form'
import { DateText, Ltr, Num, Price, TimeOfDay } from '../../components/Numbers'
import { Template } from '../../components/Template'
import { changeSalePrice, type PriceRefusal, type Ticket } from '../../data'
import { useOnline } from '../../hooks/useOnline'
import { useI18n } from '../../i18n/context'
import { amountDraft } from '../../lib/amount'
import { proErrorMessage } from '../errors'
import { parsePrice } from '../price'
import { priceDiff, priceErrorKey } from './priceDiff'
import { netTotal } from './returns'

/** Shown with the button absent: these members have nothing to change here. Undefined: before 077. */
export const canOfferPriceChange = (ticket: Ticket) =>
  ticket.price_refusal !== undefined && !['viewer_read_only', 'not_your_sale', 'sale_not_today', 'sale_not_found', 'subscription_inactive'].includes(ticket.price_refusal ?? '')

/** « from X to Y (±Z) ». */
export function Change({ from, to }: { from: number; to: number }) {
  const { t } = useI18n()
  const delta = Math.round((to - from) * 100) / 100
  return (
    <span className="inline-flex flex-wrap items-baseline gap-x-1.5">
      <span className="text-slate">{t.priceChange.from}</span>
      <Price value={from} />
      <span className="text-slate">{t.priceChange.to}</span>
      <strong>
        <Price value={to} />
      </strong>
      <Ltr>
        ({delta > 0 ? '+' : delta < 0 ? '−' : ''}
        <Num value={Math.abs(delta)} />)
      </Ltr>
    </span>
  )
}

/** The corrections of a sale's prices, newest first. */
export function PriceHistory({ ticket }: { ticket: Ticket }) {
  const { t } = useI18n()
  return ticket.price_changes?.map((c) => (
    <div key={`${c.at}-${c.sale_id}`} className="flex items-start gap-2 text-sm text-slate">
      <History size={16} aria-hidden="true" className="mt-0.5 shrink-0" />
      <div className="min-w-0">
        <p>
          <Template text={t.priceChange.changedBy} values={{ name: <bdi>{c.by ?? t.transactions.deletedAccount}</bdi> }} />
          {' · '}
          <DateText day={new Date(c.at).toISOString().slice(0, 10)} /> · <TimeOfDay iso={c.at} />
          {c.closed_day && <span className="font-semibold text-warn-ink"> · {t.tickets.afterClosing}</span>}
        </p>
        <p className="flex flex-wrap gap-x-2">
          <bdi>{ticket.lines.find((l) => l.sale_id === c.sale_id)?.name}</bdi>
          <Change from={c.old} to={c.new} />
        </p>
      </div>
    </div>
  ))
}

/** A new price for one box of one line. The quantity changes by a return only. */
export function PriceChangeForm({ pharmacyId, ticket, onDone }: { pharmacyId: string; ticket: Ticket; onDone: () => void }) {
  const { t } = useI18n()
  const tp = t.priceChange
  const online = useOnline()
  const usable = ticket.lines.filter((l) => !l.returned_quantity && l.unit_price !== null && l.amount !== null)
  const [saleId, setSaleId] = useState(usable.length === 1 ? usable[0].sale_id : '')
  const [text, setText] = useState('')
  // The owner is asked once more when the day is closed.
  const [closed, setClosed] = useState(ticket.day_closed ?? false)
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<string | null>(null)

  const refusal: PriceRefusal | null | undefined = ticket.price_refusal
  if (refusal) return <Alert kind="info">{proErrorMessage({ message: refusal }, t)}</Alert>
  if (usable.length === 0) return <Alert kind="info">{tp.allReturned}</Alert>

  const line = usable.find((l) => l.sale_id === saleId)
  const price = parsePrice(text)
  const diff = line && price !== null ? priceDiff({ quantity: line.quantity, unit_price: line.unit_price!, amount: line.amount! }, netTotal(ticket), price) : null
  const changed = !!line && price !== null && price !== line.unit_price && diff!.amount >= 0
  const onCredit = ticket.payments.some((p) => p.method === 'credit')

  const submit = async () => {
    if (!changed || busy) return
    if (!navigator.onLine) return setError(t.returns.needsConnection)
    setBusy(true)
    setError(null)
    try {
      await changeSalePrice(pharmacyId, { saleId: line.sale_id, oldPrice: line.unit_price!, newPrice: price, confirmClosed: closed })
      onDone()
    } catch (e) {
      // Closed since the list was read: warn, and the next press confirms.
      if ((e as Error).message === 'day_closed_confirm') setClosed(true)
      else {
        const key = priceErrorKey((e as Error).message)
        setError(key ? tp[key] : proErrorMessage(e, t))
      }
      setBusy(false)
    }
  }

  return (
    <Form
      onSubmit={(e) => {
        e.preventDefault()
        void submit()
      }}
      className="flex flex-col gap-3"
    >
      {closed && (
        <p role="alert" className="flex items-start gap-2 rounded-card bg-warn-soft p-3 font-semibold">
          <TriangleAlert size={20} aria-hidden="true" className="mt-0.5 shrink-0 text-warn-ink" />
          {tp.closedWarning}
        </p>
      )}
      {!online && <Alert kind="error">{t.returns.needsConnection}</Alert>}
      <fieldset className="flex flex-col gap-2">
        <legend className="mb-1.5 text-sm font-medium">{tp.which}</legend>
        {ticket.lines.map((l) => {
          const free = usable.includes(l)
          return (
            <label key={l.sale_id} className={`flex items-start gap-3 rounded-control border-2 p-2 text-sm ${saleId === l.sale_id ? 'border-navy' : 'border-edge'}`}>
              <input type="radio" name="line" className="mt-1 size-4 accent-navy" disabled={!free} checked={saleId === l.sale_id} onChange={() => setSaleId(l.sale_id)} />
              <span className="min-w-0">
                <span className="block font-semibold break-words">
                  <Num value={l.quantity} /> × <bdi>{l.name}</bdi>
                </span>
                {l.unit_price !== null && (
                  <span className="text-slate">
                    {t.tickets.paid}: <Price value={l.unit_price} />
                  </span>
                )}
                {!free && <span className="block text-warn-ink">{l.returned_quantity ? t.pro.errors.line_returned : t.transactions.noprice}</span>}
              </span>
            </label>
          )
        })}
      </fieldset>
      {line && (
        <TextField label={tp.newPrice} inputMode="decimal" dir="ltr" autoComplete="off" value={text} onChange={(e) => setText(amountDraft(e.target.value))} hint={<AmountEcho text={text} />} />
      )}
      {changed && (
        <dl role="status" className="flex flex-col gap-1 rounded-control bg-mist p-3">
          <div className="flex flex-wrap justify-between gap-2">
            <dt>{tp.lineAmount}</dt>
            <dd>
              <Change from={line.amount!} to={diff!.amount} />
            </dd>
          </div>
          <div className="flex flex-wrap justify-between gap-2 font-bold">
            <dt>{tp.saleTotal}</dt>
            <dd>
              <Change from={netTotal(ticket)} to={diff!.total} />
            </dd>
          </div>
          <p className="text-sm font-semibold text-warn-ink">{onCredit ? tp.debtFollows : diff!.delta > 0 ? tp.collect : tp.giveBack}</p>
        </dl>
      )}
      {error && <Alert kind="error">{error}</Alert>}
      <Button type="submit" loading={busy} loadingLabel={t.common.loading} disabled={!changed || !online}>
        {tp.confirm}
      </Button>
    </Form>
  )
}
