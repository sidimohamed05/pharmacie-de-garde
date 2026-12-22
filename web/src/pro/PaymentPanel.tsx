import { Check, Copy, ImagePlus, Receipt, Send, X } from 'lucide-react'
import { useCallback, useEffect, useId, useState, type FormEvent } from 'react'
import { Alert, Button, Form } from '../components/Form'
import { DayText, Ltr, Price } from '../components/Numbers'
import { Plural, Template } from '../components/Template'
import { Chip, ChipRow } from '../components/ui/Chip'
import {
  createPaymentRequest,
  getMyPaymentRequests,
  getPaymentOptions,
  getReceiptUrl,
  uploadPaymentReceipt,
  type PaymentMethod,
  type PaymentOptions,
  type PaymentRequest,
} from '../data'
import { useI18n } from '../i18n/context'
import { proErrorMessage } from './errors'
import { PAYMENT_LOOK } from './paymentLook'

const day = (iso: string) => iso.slice(0, 10) // Nouakchott time is UTC

/** Copy button with a short « copied » state. */
export function CopyButton({ text, label, copied }: { text: string; label: string; copied: string }) {
  const [done, setDone] = useState(false)
  return (
    <button
      type="button"
      onClick={async () => {
        try {
          await navigator.clipboard.writeText(text)
          setDone(true)
          window.setTimeout(() => setDone(false), 2000)
        } catch {
          // Clipboard refused (old browser): the number stays selectable.
        }
      }}
      className="inline-flex h-11 shrink-0 items-center gap-1.5 rounded-control border border-edge bg-white px-3 text-sm font-medium hover:border-teal hover:bg-teal-soft"
    >
      {done ? <Check size={16} aria-hidden="true" /> : <Copy size={16} aria-hidden="true" />}
      <span aria-live="polite">{done ? copied : label}</span>
    </button>
  )
}

/** Opens a receipt with a short signed link (the bucket is private). */
export function ReceiptLink({ path, label }: { path: string; label: string }) {
  const { t } = useI18n()
  const [error, setError] = useState<string | null>(null)
  return (
    <>
      <button
        type="button"
        onClick={async () => {
          // Opened before the await so that phone browsers do not block it as a popup.
          const tab = window.open('', '_blank')
          if (tab) tab.opener = null
          try {
            const url = await getReceiptUrl(path)
            if (tab) tab.location.href = url
            else window.location.assign(url)
          } catch (e) {
            tab?.close()
            setError(proErrorMessage(e, t))
          }
        }}
        className="inline-flex items-center gap-1.5 self-start text-sm font-semibold text-teal-dark underline-offset-2 hover:underline"
      >
        <Receipt size={16} aria-hidden="true" />
        {label}
      </button>
      {error && <Alert kind="error">{error}</Alert>}
    </>
  )
}

/** Owner: pay by phone (Bankily, Masrvi, Sedad), then the history of the requests (031). */
export function PaymentPanel({ pharmacyId }: { pharmacyId: string }) {
  const { t } = useI18n()
  const [options, setOptions] = useState<PaymentOptions | null>(null)
  const [history, setHistory] = useState<PaymentRequest[] | null>(null)
  const [error, setError] = useState<string | null>(null)

  const loadHistory = useCallback(async () => {
    try {
      setHistory(await getMyPaymentRequests(pharmacyId))
    } catch (e) {
      setError(proErrorMessage(e, t))
    }
  }, [pharmacyId, t])

  useEffect(() => {
    let active = true
    Promise.all([getPaymentOptions(), getMyPaymentRequests(pharmacyId)])
      .then(([o, h]) => {
        if (!active) return
        setOptions(o)
        setHistory(h)
      })
      .catch((e) => active && setError(proErrorMessage(e, t)))
    return () => {
      active = false
    }
  }, [pharmacyId, t])

  const pending = history?.filter((r) => r.status === 'pending').length ?? 0
  return (
    <>
      {error && <Alert kind="error">{error}</Alert>}
      {options && history && (
        <PaymentForm pharmacyId={pharmacyId} options={options} full={pending >= options.max_pending} onSent={() => void loadHistory()} />
      )}
      {history && <PaymentHistory items={history} />}
    </>
  )
}

function PaymentForm({ pharmacyId, options, full, onSent }: { pharmacyId: string; options: PaymentOptions; full: boolean; onSent: () => void }) {
  const { t } = useI18n()
  const tp = t.subscription.pay
  const ids = { reference: useId(), receipt: useId() }
  const [method, setMethod] = useState<PaymentMethod | null>(options.methods[0]?.method ?? null)
  const [months, setMonths] = useState(1)
  const [reference, setReference] = useState('')
  const [receipt, setReceipt] = useState<File | null>(null)
  const [busy, setBusy] = useState(false)
  const [done, setDone] = useState<'sent' | 'receiptFailed' | null>(null)
  const [error, setError] = useState<string | null>(null)
  const chosen = options.methods.find((m) => m.method === method) ?? null

  if (options.methods.length === 0) {
    return (
      <section className="flex flex-col gap-3 rounded-card bg-white p-5">
        <h2 className="text-lg">{tp.title}</h2>
        <p className="font-display text-xl font-extrabold">
          <Template text={tp.perMonth} values={{ price: <Price value={options.price_mru} /> }} />
        </p>
        <Alert kind="info">{tp.unavailable}</Alert>
      </section>
    )
  }

  const submit = async (event: FormEvent) => {
    event.preventDefault()
    if (!chosen) return
    setBusy(true)
    setDone(null)
    setError(null)
    try {
      const made = await createPaymentRequest(pharmacyId, chosen.method, reference, months)
      let receiptSent = true
      if (receipt) {
        try {
          await uploadPaymentReceipt(made.receipt_folder, receipt)
        } catch (e) {
          console.error('[pay] receipt', e)
          receiptSent = false
        }
      }
      setReference('')
      setReceipt(null)
      setDone(receiptSent ? 'sent' : 'receiptFailed')
      onSent()
    } catch (e) {
      setError(proErrorMessage(e, t))
    } finally {
      setBusy(false)
    }
  }

  return (
    <Form onSubmit={submit} className="flex flex-col gap-4 rounded-card bg-white p-5">
      <div className="flex flex-col gap-1">
        <h2 className="text-lg">{tp.title}</h2>
        <p className="font-display text-xl font-extrabold">
          <Template text={tp.perMonth} values={{ price: <Price value={options.price_mru} /> }} />
        </p>
        <p className="text-sm text-slate">{tp.intro}</p>
      </div>

      <ChipRow label={tp.method}>
        {options.methods.map((m) => (
          <Chip key={m.method} selected={method === m.method} aria-pressed={method === m.method} onClick={() => setMethod(m.method)}>
            {tp.methods[m.method]}
          </Chip>
        ))}
      </ChipRow>

      <ChipRow label={tp.months}>
        {options.months.map((n) => (
          <Chip key={n} selected={months === n} aria-pressed={months === n} onClick={() => setMonths(n)}>
            <Plural n={n} forms={tp.monthsN} />
          </Chip>
        ))}
      </ChipRow>

      {chosen && (
        <div className="flex flex-col gap-2 rounded-control bg-mist p-4">
          <p className="text-lg font-bold">
            <Template text={tp.amount} values={{ amount: <Price value={options.price_mru * months} /> }} />
          </p>
          <p className="text-sm">
            <Template text={tp.sendTo} values={{ method: <bdi>{tp.methods[chosen.method]}</bdi> }} />
          </p>
          <div className="flex items-center gap-2">
            <span className="min-w-0 flex-1 font-display text-2xl font-extrabold tracking-wider select-all">
              <Ltr>{chosen.number}</Ltr>
            </span>
            <CopyButton text={chosen.number} label={tp.copy} copied={tp.copied} />
          </div>
        </div>
      )}

      <div className="flex flex-col gap-1.5">
        <label htmlFor={ids.reference} className="text-sm font-semibold">
          {tp.reference}
        </label>
        <input
          id={ids.reference}
          dir="ltr"
          required
          autoComplete="off"
          autoCapitalize="characters"
          spellCheck={false}
          minLength={4}
          maxLength={60}
          className="h-12 w-full rounded-control border border-edge bg-white px-3 text-center text-lg font-semibold tracking-wider uppercase focus-visible:outline-2 focus-visible:outline-navy"
          value={reference}
          onChange={(e) => {
            setReference(e.target.value)
            setDone(null)
          }}
        />
        <p className="text-xs text-slate">{tp.referenceHint}</p>
      </div>

      <div className="flex flex-col gap-1.5">
        <span className="text-sm font-semibold">{tp.receipt}</span>
        {receipt ? (
          <div className="flex items-center gap-2 rounded-control border border-edge px-3 py-2 text-sm">
            <ImagePlus size={18} aria-hidden="true" className="shrink-0 text-teal-dark" />
            <bdi className="min-w-0 flex-1 truncate">{receipt.name}</bdi>
            <button type="button" onClick={() => setReceipt(null)} aria-label={tp.removeReceipt} className="flex size-9 items-center justify-center rounded-control hover:bg-mist">
              <X size={18} aria-hidden="true" />
            </button>
          </div>
        ) : (
          <label
            htmlFor={ids.receipt}
            className="inline-flex h-11 cursor-pointer items-center gap-2 self-start rounded-control border border-dashed border-edge px-4 text-sm font-medium hover:border-teal hover:bg-teal-soft"
          >
            <ImagePlus size={18} aria-hidden="true" />
            {tp.receipt}
          </label>
        )}
        <input
          id={ids.receipt}
          type="file"
          accept="image/*"
          className="sr-only"
          onChange={(e) => {
            const file = e.target.files?.[0] ?? null
            e.target.value = ''
            if (file && !file.type.startsWith('image/')) {
              setError(t.pro.errors.receipt_not_image)
              return
            }
            setError(null)
            setReceipt(file)
          }}
        />
        <p className="text-xs text-slate">{tp.receiptHint}</p>
      </div>

      {full && <Alert kind="info">{tp.maxPending}</Alert>}
      {error && <Alert kind="error">{error}</Alert>}
      {done && <Alert kind={done === 'sent' ? 'success' : 'info'}>{done === 'sent' ? tp.sent : tp.receiptFailed}</Alert>}
      <Button type="submit" loading={busy} disabled={full || !chosen || reference.trim().length < 4} className="!h-12">
        <Send size={18} aria-hidden="true" />
        {tp.send}
      </Button>
    </Form>
  )
}

function PaymentHistory({ items }: { items: PaymentRequest[] }) {
  const { t } = useI18n()
  const tp = t.subscription.pay
  return (
    <section className="flex flex-col gap-3 rounded-card bg-white p-5">
      <h2 className="text-lg">{tp.history}</h2>
      {items.length === 0 ? (
        <p className="text-sm text-slate">{tp.noHistory}</p>
      ) : (
        <ul className="flex flex-col divide-y divide-edge">
          {items.map((r) => {
            const { icon: Icon, className } = PAYMENT_LOOK[r.status]
            return (
              <li key={r.id} className="flex flex-col gap-1.5 py-3 text-sm first:pt-0 last:pb-0">
                <div className="flex flex-wrap items-center justify-between gap-2">
                  <p className="font-semibold">
                    <Price value={r.amount_mru} /> · <Plural n={r.months} forms={tp.monthsN} /> · <bdi>{tp.methods[r.method]}</bdi>
                  </p>
                  <span className={`inline-flex items-center gap-1 rounded-[10px] px-2 py-1 text-xs font-semibold ${className}`}>
                    <Icon size={14} aria-hidden="true" />
                    {tp.status[r.status]}
                  </span>
                </div>
                <p className="text-slate">
                  {tp.reference}: <Ltr>{r.reference}</Ltr> · <Template text={tp.sentOn} values={{ date: <DayText day={day(r.created_at)} /> }} />
                </p>
                {r.status === 'rejected' && r.reject_reason && (
                  <p className="font-medium text-danger">
                    <Template text={tp.reason} values={{ reason: <bdi>{r.reject_reason}</bdi> }} />
                  </p>
                )}
                {r.status === 'confirmed' && r.ends_at_after && (
                  <p className="text-teal-dark">
                    <Template text={tp.validUntil} values={{ date: <DayText day={day(r.ends_at_after)} /> }} />
                  </p>
                )}
                {r.receipt_path && <ReceiptLink path={r.receipt_path} label={tp.seeReceipt} />}
              </li>
            )
          })}
        </ul>
      )}
    </section>
  )
}
