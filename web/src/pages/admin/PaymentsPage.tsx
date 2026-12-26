import { Check, LoaderCircle, Settings, Wallet, X } from 'lucide-react'
import { useCallback, useEffect, useId, useState, type FormEvent, type ReactNode } from 'react'
import { AmountEcho } from '../../components/AmountEcho'
import { parseAmount } from '../../lib/amount'
import { Alert, Button, Form, TextField } from '../../components/Form'
import { DayText, Ltr, Phone, Price, TimeOfDay } from '../../components/Numbers'
import { Plural, Template } from '../../components/Template'
import { BottomSheet } from '../../components/ui/BottomSheet'
import {
  ADMIN_PAYMENTS_PAGE,
  confirmPayment,
  getAdminPayments,
  getPaymentSettings,
  PAYMENT_METHODS,
  rejectPayment,
  setPaymentSettings,
  type AdminPaymentRequest,
  type PaymentSettings,
} from '../../data'
import { useI18n } from '../../i18n/context'
import { proErrorMessage } from '../../pro/errors'
import { CopyButton, ReceiptLink } from '../../pro/PaymentPanel'
import { PAYMENT_LOOK } from '../../pro/paymentLook'
import { ProPage } from '../../pro/ProPage'

const day = (iso: string) => iso.slice(0, 10) // Nouakchott time is UTC
type Decision = { kind: 'confirm' | 'reject'; item: AdminPaymentRequest }

/** Supervisor: transfers declared by the owners, waiting ones first (031). */
export default function PaymentsPage() {
  const { t } = useI18n()
  const tp = t.admin.payments
  const [items, setItems] = useState<AdminPaymentRequest[] | null>(null)
  const [pending, setPending] = useState(0)
  const [more, setMore] = useState(false)
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<string | null>(null)
  const [notice, setNotice] = useState<ReactNode>(null)
  const [decision, setDecision] = useState<Decision | null>(null)

  const load = useCallback(async () => {
    try {
      const first = await getAdminPayments(0)
      setItems(first.items)
      setPending(first.pending)
      setMore(first.items.length === ADMIN_PAYMENTS_PAGE)
      setError(null)
    } catch (e) {
      setError(proErrorMessage(e, t))
    }
  }, [t])
  useEffect(() => {
    let active = true
    getAdminPayments(0)
      .then((first) => {
        if (!active) return
        setItems(first.items)
        setPending(first.pending)
        setMore(first.items.length === ADMIN_PAYMENTS_PAGE)
      })
      .catch((e) => active && setError(proErrorMessage(e, t)))
    return () => {
      active = false
    }
  }, [t])

  const next = async () => {
    setBusy(true)
    try {
      const page = await getAdminPayments(items?.length ?? 0)
      setItems((list) => [...(list ?? []), ...page.items])
      setMore(page.items.length === ADMIN_PAYMENTS_PAGE)
    } catch (e) {
      setError(proErrorMessage(e, t))
    } finally {
      setBusy(false)
    }
  }

  return (
    <ProPage title={tp.title} subtitle={tp.subtitle} icon={Wallet} back="/pro/settings" trail={[{ label: t.proNav.settings, to: '/pro/settings' }]}>
      <SettingsCard />
      {error && <Alert kind="error">{error}</Alert>}
      {notice && <Alert kind="success">{notice}</Alert>}
      {!items ? (
        !error && (
          <p role="status" className="inline-flex items-center gap-2 text-slate">
            <LoaderCircle size={18} aria-hidden="true" className="motion-safe:animate-spin" />
            {t.common.loading}
          </p>
        )
      ) : (
        <>
          <p className="font-semibold">{pending > 0 ? <Plural n={pending} forms={tp.pending} /> : tp.noPending}</p>
          {items.length === 0 ? (
            <p className="text-slate">{tp.empty}</p>
          ) : (
            <ul className="flex flex-col gap-3">
              {items.map((item) => (
                <PaymentCard key={item.id} item={item} onDecide={(kind) => setDecision({ kind, item })} />
              ))}
            </ul>
          )}
          {more && (
            <Button variant="secondary" loading={busy} onClick={() => void next()} className="self-center">
              {tp.more}
            </Button>
          )}
        </>
      )}
      {decision && (
        <DecisionSheet
          decision={decision}
          onClose={() => setDecision(null)}
          onDone={(message) => {
            setDecision(null)
            setNotice(message)
            void load()
          }}
        />
      )}
    </ProPage>
  )
}

function PaymentCard({ item, onDecide }: { item: AdminPaymentRequest; onDecide: (kind: Decision['kind']) => void }) {
  const { t } = useI18n()
  const tp = t.admin.payments
  const pay = t.subscription.pay
  const { icon: Icon, className } = PAYMENT_LOOK[item.status]
  const waiting = item.status === 'pending'
  return (
    <li className={`flex flex-col gap-2 rounded-card bg-white p-4 text-sm ${waiting ? 'border-2 border-warn-ink' : ''}`}>
      <div className="flex flex-wrap items-start justify-between gap-2">
        <div className="min-w-0">
          <p className="text-base font-bold">
            <bdi>{item.pharmacy_name}</bdi>
          </p>
          <p className="text-slate">
            <Template text={tp.owner} values={{ name: <bdi>{item.owner_name ?? '—'}</bdi> }} />
            {item.owner_phone && (
              <>
                {' · '}
                <Phone value={item.owner_phone} />
              </>
            )}
          </p>
        </div>
        <span className={`inline-flex shrink-0 items-center gap-1 rounded-[10px] px-2 py-1 text-xs font-semibold ${className}`}>
          <Icon size={14} aria-hidden="true" />
          {pay.status[item.status]}
        </span>
      </div>
      <p className="text-lg font-bold">
        <Price value={item.amount_mru} /> · <Plural n={item.months} forms={pay.monthsN} />
      </p>
      <p>
        <Template
          text={tp.sentTo}
          values={{ method: <bdi className="font-semibold">{pay.methods[item.method]}</bdi>, number: <Ltr>{item.receiver ?? '—'}</Ltr> }}
        />
      </p>
      <div className="flex items-center gap-2 rounded-control bg-mist px-3 py-2">
        <div className="min-w-0 flex-1">
          <p className="text-xs text-slate">{tp.reference}</p>
          <p className="truncate font-display text-lg font-extrabold tracking-wider select-all">
            <Ltr>{item.reference}</Ltr>
          </p>
        </div>
        <CopyButton text={item.reference} label={tp.copy} copied={tp.copied} />
      </div>
      <p className="text-slate">
        <Template text={tp.sentOn} values={{ date: <DayText day={day(item.created_at)} />, time: <TimeOfDay iso={item.created_at} /> }} />
        {waiting && item.ends_at && (
          <>
            {' · '}
            <Template text={tp.currentEnd} values={{ date: <DayText day={day(item.ends_at)} /> }} />
          </>
        )}
      </p>
      {item.receipt_path ? <ReceiptLink path={item.receipt_path} label={tp.receipt} /> : <p className="text-slate">{tp.noReceipt}</p>}
      {item.status === 'rejected' && item.reject_reason && (
        <p className="font-medium text-danger">
          <Template text={pay.reason} values={{ reason: <bdi>{item.reject_reason}</bdi> }} />
        </p>
      )}
      {item.status === 'confirmed' && item.ends_at_after && (
        <p className="text-teal-dark">
          <Template text={pay.validUntil} values={{ date: <DayText day={day(item.ends_at_after)} /> }} />
        </p>
      )}
      {!waiting && item.decided_at && (
        <p className="text-slate">
          <Template text={tp.decided} values={{ name: <bdi>{item.decided_by_name ?? t.admin.subscriptions.sqlEditor}</bdi>, date: <DayText day={day(item.decided_at)} /> }} />
        </p>
      )}
      {waiting && (
        <div className="flex flex-wrap gap-2 pt-1">
          <Button type="button" onClick={() => onDecide('confirm')}>
            <Check size={18} aria-hidden="true" />
            {tp.confirm}
          </Button>
          <Button type="button" variant="secondary" onClick={() => onDecide('reject')}>
            <X size={18} aria-hidden="true" />
            {tp.reject}
          </Button>
        </div>
      )}
    </li>
  )
}

function DecisionSheet({ decision, onClose, onDone }: { decision: Decision; onClose: () => void; onDone: (message: ReactNode) => void }) {
  const { t } = useI18n()
  const tp = t.admin.payments
  const pay = t.subscription.pay
  const { kind, item } = decision
  const reasonId = useId()
  const [reason, setReason] = useState('')
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<string | null>(null)
  const name = <bdi>{item.pharmacy_name}</bdi>

  const submit = async (event: FormEvent) => {
    event.preventDefault()
    setBusy(true)
    setError(null)
    try {
      if (kind === 'confirm') {
        const ends = await confirmPayment(item.id)
        onDone(<Template text={tp.confirmed} values={{ name, date: <DayText day={day(ends)} /> }} />)
      } else {
        await rejectPayment(item.id, reason)
        onDone(tp.rejected)
      }
    } catch (e) {
      setError(proErrorMessage(e, t))
    } finally {
      setBusy(false)
    }
  }

  return (
    <BottomSheet open onClose={onClose} title={<Template text={kind === 'confirm' ? tp.confirmTitle : tp.rejectTitle} values={{ name }} />}>
      <Form onSubmit={submit} className="flex flex-col gap-3">
        {kind === 'confirm' ? (
          <p>
            <Template
              text={tp.confirmText}
              values={{
                amount: <Price value={item.amount_mru} />,
                reference: <Ltr>{item.reference}</Ltr>,
                months: <Plural n={item.months} forms={pay.monthsN} />,
              }}
            />
          </p>
        ) : (
          <div className="flex flex-col gap-1.5">
            <label htmlFor={reasonId} className="text-sm font-medium">
              {tp.reasonLabel}
            </label>
            <textarea
              id={reasonId}
              required
              maxLength={300}
              rows={3}
              placeholder={tp.reasonPlaceholder}
              className="w-full rounded-control border border-edge bg-white p-3 placeholder:text-slate focus-visible:outline-2 focus-visible:outline-navy"
              value={reason}
              onChange={(e) => setReason(e.target.value)}
            />
          </div>
        )}
        {error && <Alert kind="error">{error}</Alert>}
        <div className="flex flex-wrap gap-2">
          <Button type="submit" loading={busy} disabled={kind === 'reject' && reason.trim().length === 0}>
            {kind === 'confirm' ? <Check size={18} aria-hidden="true" /> : <X size={18} aria-hidden="true" />}
            {kind === 'confirm' ? tp.confirm : tp.rejectButton}
          </Button>
          <Button type="button" variant="secondary" onClick={onClose}>
            {tp.cancel}
          </Button>
        </div>
      </Form>
    </BottomSheet>
  )
}

/** Monthly price and receiving numbers; closed by default (rarely changed). */
function SettingsCard() {
  const { t } = useI18n()
  const tp = t.admin.payments
  const pay = t.subscription.pay
  const [open, setOpen] = useState(false)
  const [form, setForm] = useState<PaymentSettings | null>(null)
  const [price, setPrice] = useState('')
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<string | null>(null)
  const [saved, setSaved] = useState(false)

  useEffect(() => {
    if (!open || form) return
    let active = true
    getPaymentSettings()
      .then((s) => {
        if (!active) return
        setForm(s)
        setPrice(String(s.price_mru))
      })
      .catch((e) => active && setError(proErrorMessage(e, t)))
    return () => {
      active = false
    }
  }, [open, form, t])

  const submit = async (event: FormEvent) => {
    event.preventDefault()
    if (!form) return
    setBusy(true)
    setError(null)
    setSaved(false)
    try {
      const value = parseAmount(price)
      if (value === null) throw new Error('invalid_monthly_price')
      await setPaymentSettings({ ...form, price_mru: value })
      setSaved(true)
      setForm(null) // read again: the server cleans the numbers
    } catch (e) {
      setError(proErrorMessage(e, t, { invalid_price: 'invalid_monthly_price' }))
    } finally {
      setBusy(false)
    }
  }

  return (
    <details className="rounded-card bg-white p-4" open={open} onToggle={(e) => setOpen(e.currentTarget.open)}>
      <summary className="flex cursor-pointer items-center gap-2 font-semibold">
        <Settings size={18} aria-hidden="true" />
        {tp.settings}
      </summary>
      <Form onSubmit={submit} className="mt-4 flex flex-col gap-3">
        <p className="text-sm text-slate">{tp.settingsHint}</p>
        {!form ? (
          !error && (
            <p role="status" className="inline-flex items-center gap-2 text-slate">
              <LoaderCircle size={18} aria-hidden="true" className="motion-safe:animate-spin" />
              {t.common.loading}
            </p>
          )
        ) : (
          <>
            <TextField label={tp.price} inputMode="decimal" dir="ltr" required value={price} onChange={(e) => setPrice(e.target.value)} hint={<AmountEcho text={price} />} />
            {PAYMENT_METHODS.map((m) => {
              const key = `${m}_number` as const
              return (
                <TextField
                  key={m}
                  label={tp.numberOf.replace('{method}', pay.methods[m])}
                  inputMode="numeric"
                  dir="ltr"
                  autoComplete="off"
                  value={form[key] ?? ''}
                  onChange={(e) => setForm({ ...form, [key]: e.target.value })}
                />
              )
            })}
            <Button type="submit" loading={busy} className="self-start">
              {tp.save}
            </Button>
          </>
        )}
        {error && <Alert kind="error">{error}</Alert>}
        {saved && <Alert kind="success">{tp.saved}</Alert>}
      </Form>
    </details>
  )
}
