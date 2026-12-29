import { Camera, TriangleAlert, X } from 'lucide-react'
import { useEffect, useState } from 'react'
import { AmountEcho } from '../../components/AmountEcho'
import { Alert, Button, Form, TextField } from '../../components/Form'
import { DateText, Money } from '../../components/Numbers'
import { addInvoiceFile, getPurchases, getSuppliers, paySupplier, SETTLE_REASONS, settleSupplier, type PurchaseSummary, type SettleReason } from '../../data'
import { useI18n } from '../../i18n/context'
import { amountDraft, parseAmount } from '../../lib/amount'
import { proErrorMessage } from '../errors'
import { useMethods } from '../sales/methods'
import { MethodChoice } from './MethodChoice'

/**
 * All or part of what is owed, with one of the payment methods. `invoiceId` null: the pharmacist chooses the invoices
 * the payment is shared over, or none for the oldest due first. A photo of the receipt can go with it.
 */
export function PaymentForm({
  pharmacyId,
  supplierId,
  invoiceId = null,
  due,
  onPaid,
}: {
  pharmacyId: string
  supplierId: string
  invoiceId?: string | null
  due: number
  onPaid: () => void
}) {
  const { t } = useI18n()
  const tp = t.purchases
  const { methods, name } = useMethods(pharmacyId)
  // One key per form: a payment sent twice (slow network) is recorded once.
  const [key] = useState(() => crypto.randomUUID())
  const [amount, setAmount] = useState(String(due))
  const [method, setMethod] = useState('cash')
  const [reference, setReference] = useState('')
  // 084: no money leaves; a reason instead of a method.
  const [noCash, setNoCash] = useState(false)
  const [reason, setReason] = useState<SettleReason | null>(null)
  const [note, setNote] = useState('')
  const [accounts, setAccounts] = useState<string[]>([])
  const [invoices, setInvoices] = useState<PurchaseSummary[]>([])
  const [chosen, setChosen] = useState<ReadonlySet<string>>(new Set())
  const [receipt, setReceipt] = useState<File | null>(null)
  // The money is recorded but its photo was not: said before closing.
  const [photoFailed, setPhotoFailed] = useState(false)
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<string | null>(null)

  useEffect(() => {
    let active = true
    // Both are help only: without them the payment is recorded as before.
    getSuppliers(pharmacyId)
      .then((all) => active && setAccounts(all.find((s) => s.id === supplierId)?.directory?.payment_accounts ?? []))
      .catch(() => undefined)
    if (!invoiceId)
      getPurchases(pharmacyId, { supplierId, status: 'approved', limit: 200 })
        .then((list) => active && setInvoices(list.invoices.filter((i) => (i.outstanding ?? 0) > 0)))
        .catch(() => undefined)
    return () => {
      active = false
    }
  }, [pharmacyId, supplierId, invoiceId])

  const chosenDue = Math.round(invoices.filter((i) => chosen.has(i.id)).reduce((sum, i) => sum + (i.outstanding ?? 0), 0) * 100) / 100
  const limit = chosen.size ? chosenDue : due
  const value = parseAmount(amount)
  const valid = value !== null && value > 0 && value <= limit && (!noCash || reason !== null)

  const toggle = (id: string) => {
    const next = new Set(chosen)
    if (!next.delete(id)) next.add(id)
    setChosen(next)
    const sum = invoices.filter((i) => next.has(i.id)).reduce((total, i) => total + (i.outstanding ?? 0), 0)
    setAmount(String(next.size ? Math.round(sum * 100) / 100 : due))
  }

  if (photoFailed) {
    return (
      <div className="flex flex-col gap-3">
        <Alert kind="error">{tp.receiptFailed}</Alert>
        <Button type="button" onClick={onPaid}>
          {tp.close}
        </Button>
      </div>
    )
  }

  return (
    <Form
      onSubmit={async (e) => {
        e.preventDefault()
        if (!valid || busy) return
        setBusy(true)
        setError(null)
        try {
          const paid = { key, supplierId, invoiceId, invoiceIds: chosen.size ? [...chosen] : null, amount: value }
          if (noCash) await settleSupplier(pharmacyId, { ...paid, reason: reason!, note })
          else await paySupplier(pharmacyId, { ...paid, method, reference })
        } catch (err) {
          setError(proErrorMessage(err, t))
          setBusy(false)
          return
        }
        if (receipt) {
          try {
            await addInvoiceFile(pharmacyId, key, receipt)
          } catch {
            setPhotoFailed(true)
            return
          }
        }
        onPaid()
      }}
      className="flex flex-col gap-3"
    >
      <p className="font-bold">
        {tp.owed}: <Money value={due} />
      </p>
      {accounts.length > 0 && (
        <div className="rounded-control bg-mist p-2 text-sm">
          <p className="font-bold">{t.directory.paymentAccounts}</p>
          <ul>
            {accounts.map((account) => (
              <li key={account} className="break-words select-all">
                <bdi>{account}</bdi>
              </li>
            ))}
          </ul>
        </div>
      )}
      {invoices.length > 0 && (
        <fieldset className="flex flex-col gap-1 rounded-control border border-edge p-2">
          <legend className="px-1 text-sm font-bold">{tp.payWhich}</legend>
          <p className="text-sm text-slate">{tp.payOldest}</p>
          <ul className="max-h-48 overflow-y-auto">
            {invoices.map((i) => (
              <li key={i.id}>
                <label className="flex min-h-11 items-center gap-2 text-sm">
                  <input type="checkbox" className="size-5 shrink-0 accent-navy" checked={chosen.has(i.id)} onChange={() => toggle(i.id)} />
                  <span className="min-w-0 flex-1">
                    <bdi dir="ltr">{i.ref}</bdi> · <DateText day={i.date} />
                  </span>
                  <span className="shrink-0 font-bold">
                    <Money value={i.outstanding ?? 0} />
                  </span>
                </label>
              </li>
            ))}
          </ul>
        </fieldset>
      )}
      <TextField
        label={`${tp.amount} (${t.units.currency})`}
        inputMode="decimal"
        dir="ltr"
        required
        autoComplete="off"
        value={amount}
        onChange={(e) => setAmount(amountDraft(e.target.value))}
        hint={
          <>
            <AmountEcho text={amount} />
            {value !== null && value > limit && (
              <span className="inline-flex items-center gap-1 font-medium text-danger">
                <TriangleAlert size={14} aria-hidden="true" />
                {t.pro.errors.amount_too_high}
              </span>
            )}
          </>
        }
      />
      <label className="flex min-h-11 items-center gap-2 rounded-control border border-edge px-2 text-sm font-bold">
        <input type="checkbox" className="size-5 shrink-0 accent-navy" checked={noCash} onChange={(e) => setNoCash(e.target.checked)} />
        {t.noCash.settle}
      </label>
      {noCash ? (
        <>
          <p className="text-sm text-slate">{t.noCash.settleHint}</p>
          <fieldset>
            <legend className="mb-1.5 text-sm font-medium">{t.noCash.reason}</legend>
            {SETTLE_REASONS.map((code) => (
              <label key={code} className="flex min-h-11 items-center gap-2 text-sm">
                <input type="radio" name="settle-reason" className="size-5 shrink-0 accent-navy" checked={reason === code} onChange={() => setReason(code)} />
                {t.noCash.settleReasons[code]}
              </label>
            ))}
          </fieldset>
          <TextField label={t.noCash.note} maxLength={300} autoComplete="off" value={note} onChange={(e) => setNote(e.target.value)} />
        </>
      ) : (
        <>
          <MethodChoice methods={methods} name={name} value={method} onChange={setMethod} />
          {method !== 'cash' && (
            <TextField label={tp.reference} dir="ltr" maxLength={60} autoComplete="off" value={reference} onChange={(e) => setReference(e.target.value)} />
          )}
          {method === 'cash' && <p className="text-sm text-slate">{tp.cashNote}</p>}
        </>
      )}
      <div className="flex flex-wrap items-center gap-2">
        <label className="inline-flex min-h-11 cursor-pointer items-center gap-2 rounded-control border border-edge bg-white px-3 text-sm font-bold hover:bg-mist focus-within:outline-2 focus-within:outline-navy">
          <Camera size={18} aria-hidden="true" />
          {tp.receiptPhoto}
          <input type="file" accept="image/*" className="sr-only" onChange={(e) => setReceipt(e.target.files?.[0] ?? null)} />
        </label>
        {receipt && (
          <span className="inline-flex min-w-0 items-center gap-1 text-sm">
            <bdi className="max-w-48 truncate">{receipt.name}</bdi>
            <button type="button" aria-label={tp.removePhoto} onClick={() => setReceipt(null)} className="inline-flex size-9 items-center justify-center rounded-control border border-edge">
              <X size={16} aria-hidden="true" />
            </button>
          </span>
        )}
      </div>
      {error && <Alert kind="error">{error}</Alert>}
      <Button type="submit" loading={busy} disabled={!valid}>
        {noCash ? t.noCash.recordSettle : tp.recordPayment}
      </Button>
    </Form>
  )
}
