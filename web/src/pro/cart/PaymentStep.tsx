import { ArrowLeft, ArrowRight, Check } from 'lucide-react'
import { useState } from 'react'
import { AmountEcho } from '../../components/AmountEcho'
import { Alert, Button, Form, TextField } from '../../components/Form'
import { Ltr, Price } from '../../components/Numbers'
import { useI18n } from '../../i18n/context'
import { amountDraft, parseAmount } from '../../lib/amount'
import type { CartPayment, SalePaymentMethod } from '../../data'
import { cents, fromCents } from './money'
import { CustomerPicker } from '../parties/CustomerPicker'
import { methodName } from './methodName'

type Part = { method: string; /** null = whatever is left. */ amount: string | null; reference: string; /** « credit » only. */ customerId?: string | null }

/** A recorded sale whose split is being corrected: it starts from what was recorded, and no cash is handed over. */
export type PaymentEdit = {
  payments: { method: string; amount: number; reference: string | null; customer_id?: string | null }[]
  submitLabel: string
}

/** The total shared between one method or several; the sale closes when nothing is left. Cash for everything by default. */
export function PaymentStep({
  pharmacyId,
  total,
  methods,
  busy,
  error,
  onBack,
  onConfirm,
  edit,
}: {
  pharmacyId: string
  total: number
  methods: SalePaymentMethod[]
  busy: boolean
  error: string | null
  /** Omitted when something else closes the step (a sheet). */
  onBack?: () => void
  edit?: PaymentEdit
  onConfirm: (payments: CartPayment[], cashReceived: number | null) => void
}) {
  const { t, dir, lang } = useI18n()
  const tc = t.cart
  const [parts, setParts] = useState<Part[]>(() =>
    edit
      ? edit.payments.map((p) => ({ method: p.method, amount: edit.payments.length === 1 ? null : String(p.amount), reference: p.reference ?? '', customerId: p.customer_id }))
      : [{ method: 'cash', amount: null, reference: '' }],
  )
  const [received, setReceived] = useState('')

  const typed = parts.reduce((n, p) => n + (p.amount === null ? 0 : cents(parseAmount(p.amount) ?? 0)), 0)
  const value = (p: Part) => (p.amount === null ? Math.max(0, cents(total) - typed) : cents(parseAmount(p.amount) ?? 0))
  const paid = parts.reduce((n, p) => n + value(p), 0)
  const left = cents(total) - paid
  const cash = parts.find((p) => p.method === 'cash')
  const cashCents = cash ? value(cash) : 0
  const got = received.trim() === '' ? null : parseAmount(received)
  const receivedShort = cash !== undefined && received.trim() !== '' && (got === null || cents(got) < cashCents)
  const credit = parts.find((p) => p.method === 'credit')
  const needsCustomer = credit !== undefined && !credit.customerId
  const ready = left === 0 && parts.every((p) => value(p) > 0) && !receivedShort && !needsCustomer

  const toggle = (code: string) =>
    setParts((list) => {
      if (list.some((p) => p.method === code)) {
        const rest = list.filter((p) => p.method !== code)
        // A single part left takes the whole total again.
        return rest.length === 1 ? [{ ...rest[0], amount: null }] : rest
      }
      if (code === 'credit') {
        // One method holding the whole total: the sale goes on credit. Adding cash then asks what was paid in cash.
        if (list.length === 1 && list[0].amount === null) return [{ method: code, amount: null, reference: '' }]
        // « 500 in cash, the rest on credit »: the credit takes what is left, the others keep the amounts shown.
        return [...list.map((p) => (p.amount === null ? { ...p, amount: String(fromCents(value(p))) } : p)), { method: code, amount: null, reference: '' }]
      }
      return [...list, { method: code, amount: list.some((p) => p.amount === null) ? '' : null, reference: '' }]
    })
  const patch = (code: string, change: Partial<Part>) => setParts((list) => list.map((p) => (p.method === code ? { ...p, ...change } : p)))

  const Back = dir === 'rtl' ? ArrowRight : ArrowLeft

  return (
    <Form
      className="flex flex-col gap-3"
      onSubmit={(e) => {
        e.preventDefault()
        if (!ready) return
        onConfirm(
          parts.map((p) => ({
            method: p.method,
            amount: fromCents(value(p)),
            ...(p.reference.trim() ? { reference: p.reference.trim() } : {}),
            ...(p.method === 'credit' && p.customerId ? { customer_id: p.customerId } : {}),
          })),
          cash && got !== null ? got : null,
        )
      }}
    >
      {onBack && (
        <Button type="button" variant="secondary" onClick={onBack} disabled={busy} className="self-start">
          <Back size={18} aria-hidden="true" />
          {tc.backToCart}
        </Button>
      )}
      <div className="rounded-card bg-navy p-4 text-white">
        <p className="text-sm text-on-navy-muted">{tc.total}</p>
        <p className="font-display text-[44px] leading-tight font-extrabold text-lime">
          <Price value={total} />
        </p>
      </div>

      <div role="group" aria-label={tc.payTitle} className="flex flex-wrap gap-2">
        {methods.map((m) => {
          const on = parts.some((p) => p.method === m.code)
          return (
            <button
              key={m.code}
              type="button"
              aria-pressed={on}
              onClick={() => toggle(m.code)}
              className={`inline-flex h-12 items-center gap-2 rounded-control border px-4 font-semibold ${on ? 'border-teal bg-teal-soft text-navy' : 'border-edge bg-white text-slate'}`}
            >
              {on && <Check size={16} aria-hidden="true" />}
              {methodName(m, lang)}
            </button>
          )
        })}
      </div>

      {parts.map((p) => {
        const method = methods.find((m) => m.code === p.method)
        if (!method) return null
        const amount = p.amount ?? (value(p) ? String(fromCents(value(p))) : '')
        return (
          <fieldset key={p.method} className="flex flex-col gap-2 rounded-card border border-edge bg-white p-3">
            <legend className="px-1 font-bold">{methodName(method, lang)}</legend>
            {method.merchant_code && (
              <p className="rounded-control bg-mist px-3 py-2">
                <span className="text-sm text-slate">{tc.merchant}</span>{' '}
                <Ltr className="text-2xl font-extrabold tracking-wide">{method.merchant_code}</Ltr>
              </p>
            )}
            <TextField
              label={tc.amount}
              inputMode="decimal"
              dir="ltr"
              autoComplete="off"
              value={amount}
              onChange={(e) => patch(p.method, { amount: amountDraft(e.target.value) })}
              hint={<AmountEcho text={amount} />}
            />
            {left !== 0 && p.amount !== null && value(p) + left > 0 && (
              <Button type="button" variant="secondary" className="self-start" onClick={() => patch(p.method, { amount: String(fromCents(value(p) + left)) })}>
                {tc.fillRest}
              </Button>
            )}
            {p.method === 'credit' ? (
              <CustomerPicker
                pharmacyId={pharmacyId}
                value={p.customerId ?? null}
                // A correction: what this sale already put on the customer is in his debt.
                amount={fromCents(value(p) - cents(edit?.payments.find((x) => x.method === 'credit' && x.customer_id === p.customerId)?.amount ?? 0))}
                onChange={(customerId) => patch(p.method, { customerId })}
              />
            ) : p.method === 'cash' ? (
              edit ? null : <>
                <TextField
                  label={tc.received}
                  inputMode="decimal"
                  dir="ltr"
                  autoComplete="off"
                  value={received}
                  aria-invalid={receivedShort || undefined}
                  onChange={(e) => setReceived(amountDraft(e.target.value))}
                  hint={
                    <>
                      <AmountEcho text={received} />
                      {receivedShort && <span className="font-medium text-danger">{tc.receivedShort}</span>}
                    </>
                  }
                />
                {got !== null && !receivedShort && (
                  <p className="flex items-baseline justify-between gap-2 rounded-control bg-teal-soft px-3 py-2" aria-live="polite">
                    <span className="font-semibold">{tc.change}</span>
                    <span className="text-2xl font-extrabold">
                      <Price value={fromCents(cents(got) - cashCents)} />
                    </span>
                  </p>
                )}
              </>
            ) : (
              <TextField label={tc.reference} dir="ltr" autoComplete="off" maxLength={60} value={p.reference} onChange={(e) => patch(p.method, { reference: e.target.value })} />
            )}
          </fieldset>
        )
      })}

      {left !== 0 && (
        <p role="status" className="flex items-baseline justify-between gap-2 rounded-card bg-warn-soft p-3">
          <span className="font-bold">{left > 0 ? tc.remaining : tc.over}</span>
          <span className="text-2xl font-extrabold">
            <Price value={fromCents(Math.abs(left))} />
          </span>
        </p>
      )}
      {needsCustomer && <p className="text-sm font-semibold text-warn-ink">{t.parties.credit.needCustomer}</p>}
      {error && <Alert kind="error">{error}</Alert>}
      <Button type="submit" loading={busy} loadingLabel={tc.selling} disabled={!ready} className="h-14 w-full text-lg">
        {edit?.submitLabel ?? tc.confirm}
      </Button>
    </Form>
  )
}
