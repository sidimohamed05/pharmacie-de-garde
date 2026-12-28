import { Ban, Check, TriangleAlert, Undo2 } from 'lucide-react'
import { useState } from 'react'
import { Alert, Button, Form } from '../../components/Form'
import { DateText, Num, Price, TimeOfDay } from '../../components/Numbers'
import { Template } from '../../components/Template'
import { DataError, returnSale, RETURN_REASONS, type ReturnReason, type SalePaymentMethod, type Ticket, type TicketReturn } from '../../data'
import { useOnline } from '../../hooks/useOnline'
import { useI18n } from '../../i18n/context'
import { proErrorMessage } from '../errors'
import { methodTone } from './methods'

const day = (iso: string) => new Date(iso).toISOString().slice(0, 10)
const cents = (n: number) => Math.round(n * 100) / 100

/** Boxes of a line that can still come back. */
const leftOnLine = (l: Ticket['lines'][number]) => l.quantity - (l.returned_quantity ?? 0)

/** What is left of a sale: its total less everything given back since, whatever the day. */
export const netTotal = (ticket: Ticket) => cents(ticket.total - (ticket.returns ?? []).reduce((sum, r) => sum + r.total, 0))

/** « Cancelled », « partly returned »: a word and an icon. */
export function ReturnBadge({ ticket }: { ticket: Ticket }) {
  const { t } = useI18n()
  if (!ticket.returned) return null
  const cancelled = ticket.returned === 'full' && ticket.returns?.some((r) => r.kind === 'cancel')
  const Icon = cancelled ? Ban : Undo2
  return (
    <span className="inline-flex items-center gap-1 rounded-full bg-warn-soft px-2.5 py-0.5 text-xs font-bold text-warn-ink">
      <Icon size={14} aria-hidden="true" />
      {ticket.returned === 'partial' ? t.returns.partly : cancelled ? t.returns.cancelled : t.returns.full}
    </span>
  )
}

/** A return under its sale: its own lines, in negative, on its own date. */
export function ReturnBlock({ entry, methodName }: { entry: TicketReturn; methodName: (code: string) => string }) {
  const { t } = useI18n()
  const tr = t.returns
  const Icon = entry.kind === 'cancel' ? Ban : Undo2
  return (
    <div className="flex flex-col gap-1 rounded-control border-s-4 border-warn-ink bg-warn-soft p-3 text-sm">
      <div className="flex items-start justify-between gap-2">
        <p className="flex items-center gap-1.5 font-bold">
          <Icon size={16} aria-hidden="true" className="shrink-0" />
          {entry.kind === 'cancel' ? tr.cancelRow : tr.returnRow}
        </p>
        <p className="shrink-0 text-base font-extrabold">
          <Price value={-entry.total} />
        </p>
      </div>
      <p>
        <DateText day={day(entry.at)} /> · <TimeOfDay iso={entry.at} />
        {' · '}
        <Template text={tr.by} values={{ name: <bdi>{entry.by ?? t.transactions.deletedAccount}</bdi> }} />
        {entry.reason && ` · ${tr.reasons[entry.reason]}`}
      </p>
      <ul>
        {entry.lines.map((l) => (
          <li key={l.sale_id} className="flex justify-between gap-2">
            <span className="min-w-0">
              <Num value={-l.quantity} /> × <bdi>{l.name}</bdi>
            </span>
            <span className="shrink-0">
              <Price value={-l.amount} />
            </span>
          </li>
        ))}
      </ul>
      <p className="flex flex-wrap gap-x-3 font-semibold">
        {entry.refunds.map((f, i) => (
          <span key={i}>
            {f.method === 'credit' ? (
              <>
                {tr.debtReduced}
                {f.customer && (
                  <>
                    {' '}
                    <bdi>{f.customer}</bdi>
                  </>
                )}
              </>
            ) : (
              <>
                {tr.refunded} · {methodName(f.method)}
              </>
            )}
            {': '}
            <Price value={f.amount} />
          </span>
        ))}
      </p>
    </div>
  )
}

/** Cancel what is left of a sale, or give some of its boxes back. Needs a connection. */
export function ReturnForm({
  pharmacyId,
  ticket,
  mode,
  methods,
  methodName,
  onDone,
}: {
  pharmacyId: string
  ticket: Ticket
  mode: 'cancel' | 'return'
  methods: SalePaymentMethod[]
  methodName: (code: string) => string
  onDone: () => void
}) {
  const { t } = useI18n()
  const tr = t.returns
  const online = useOnline()
  // One return per opening: a lost answer sent again is recorded once.
  const [key] = useState(() => crypto.randomUUID())
  const [quantities, setQuantities] = useState<Record<string, string>>({})
  const [reason, setReason] = useState<ReturnReason | null>(null)
  // null: the money goes back the way it came.
  const [method, setMethod] = useState<string | null>(null)
  const [closed, setClosed] = useState(ticket.return_needs_confirm ?? false)
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<string | null>(null)

  const lines = ticket.lines.filter((l) => leftOnLine(l) > 0)
  const chosen = lines
    .map((l) => ({ line: l, quantity: mode === 'cancel' ? leftOnLine(l) : Number(quantities[l.sale_id] ?? 0) }))
    .filter((x) => x.quantity > 0)
  const valid = chosen.length > 0 && chosen.every((x) => Number.isInteger(x.quantity) && x.quantity <= leftOnLine(x.line))
  // The server's own rounding: what was paid up to here, less what was already given back.
  const total = cents(
    chosen.reduce((sum, { line: l, quantity }) => {
      const done = l.returned_quantity ?? 0
      const paid = l.amount ?? 0
      return sum + cents((paid * (done + quantity)) / l.quantity) - cents((paid * done) / l.quantity)
    }, 0),
  )
  const onCredit = ticket.payments.some((p) => p.method === 'credit')
  // Accepted by the pharmacy, or used on this sale. « Credit » is never a way of refunding.
  const codes = methods.filter((m) => m.code !== 'credit' && (m.enabled || m.code === 'cash' || ticket.payments.some((p) => p.method === m.code))).map((m) => m.code)

  const submit = async () => {
    if (!valid || busy) return
    if (!navigator.onLine) return setError(tr.needsConnection)
    setBusy(true)
    setError(null)
    try {
      await returnSale(pharmacyId, {
        key,
        ticketId: ticket.id,
        items: mode === 'cancel' ? null : chosen.map((x) => ({ sale_id: x.line.sale_id, quantity: x.quantity })),
        reason,
        refundMethod: method,
        confirmClosed: closed,
      })
      onDone()
    } catch (e) {
      // Closed since the list was read: warn, and the next press confirms.
      if ((e as Error).message === 'day_closed_confirm') setClosed(true)
      else {
        const message = proErrorMessage(e, t)
        const line = e instanceof DataError ? ticket.lines.find((l) => l.sale_id === e.details) : undefined
        setError(message === t.pro.errors.network ? tr.needsConnection : `${line ? `${line.name}: ` : ''}${message}`)
      }
      setBusy(false)
    }
  }

  const chip = (selected: boolean) => `inline-flex min-h-11 items-center gap-1.5 rounded-control border-2 px-3 text-sm font-bold ${selected ? 'border-navy' : 'border-transparent'}`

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
          {tr.closedWarning}
        </p>
      )}
      {!online && <Alert kind="error">{tr.needsConnection}</Alert>}
      <p className="text-sm text-slate">{mode === 'cancel' ? tr.cancelText : tr.howMany}</p>
      <ul className="flex flex-col gap-2">
        {lines.map((l) => (
          <li key={l.sale_id} className="flex items-center justify-between gap-3">
            <label htmlFor={mode === 'return' ? `back-${l.sale_id}` : undefined} className="min-w-0 text-sm">
              <bdi className="block font-semibold break-words">{l.name}</bdi>
              <span className="text-slate">
                {l.form && (
                  <>
                    <bdi>{l.form}</bdi>
                    {' · '}
                  </>
                )}
                {mode === 'return' && `${tr.upTo} `}
                {mode === 'return' ? <Num value={leftOnLine(l)} /> : <>× <Num value={leftOnLine(l)} /></>}
              </span>
            </label>
            {mode === 'return' && (
              <input
                id={`back-${l.sale_id}`}
                inputMode="numeric"
                dir="ltr"
                autoComplete="off"
                placeholder="0"
                value={quantities[l.sale_id] ?? ''}
                aria-invalid={Number(quantities[l.sale_id] ?? 0) > leftOnLine(l) || undefined}
                onChange={(e) => {
                  const text = e.target.value.replace(/[٠-٩]/g, (d) => String(d.charCodeAt(0) - 0x0660)).replace(/\D/g, '')
                  setQuantities((q) => ({ ...q, [l.sale_id]: text.slice(0, 3) }))
                }}
                className="h-11 w-24 shrink-0 rounded-control border border-edge bg-white px-3 text-center aria-invalid:border-danger"
              />
            )}
          </li>
        ))}
      </ul>
      {valid && (
        <p className="flex justify-between gap-2 rounded-control bg-mist p-3 text-lg font-extrabold">
          <span>{tr.toRefund}</span>
          <Price value={total} />
        </p>
      )}

      <label className="flex flex-col gap-1.5 text-sm font-medium">
        {tr.reason}
        <select
          className="h-11 w-full rounded-control border border-edge bg-white px-3 text-navy"
          value={reason ?? ''}
          onChange={(e) => setReason((e.target.value || null) as ReturnReason | null)}
        >
          <option value="">{tr.noReason}</option>
          {RETURN_REASONS.map((r) => (
            <option key={r} value={r}>
              {tr.reasons[r]}
            </option>
          ))}
        </select>
      </label>

      <fieldset>
        <legend className="mb-1.5 text-sm font-medium">{tr.method}</legend>
        {onCredit && <p className="mb-2 text-sm font-semibold text-warn-ink">{tr.debtFirst}</p>}
        <div className="flex flex-wrap gap-2">
          <button type="button" aria-pressed={method === null} onClick={() => setMethod(null)} className={`${chip(method === null)} bg-mist`}>
            {method === null && <Check size={16} aria-hidden="true" />}
            {tr.asPaid}
          </button>
          {codes.map((code) => (
            <button key={code} type="button" aria-pressed={method === code} onClick={() => setMethod(code)} className={`${chip(method === code)} ${methodTone(code)}`}>
              {method === code && <Check size={16} aria-hidden="true" />}
              {methodName(code)}
            </button>
          ))}
        </div>
      </fieldset>

      {error && <Alert kind="error">{error}</Alert>}
      <Button type="submit" loading={busy} loadingLabel={t.common.loading} disabled={!valid || !online}>
        {mode === 'cancel' ? tr.confirmCancel : tr.confirmReturn}
      </Button>
    </Form>
  )
}
