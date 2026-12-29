import { History, PackageMinus } from 'lucide-react'
import { useEffect, useState } from 'react'
import { Alert, Button, Form, TextField } from '../components/Form'
import { DateText, Num, TimeOfDay } from '../components/Numbers'
import { Plural, Template } from '../components/Template'
import { BottomSheet } from '../components/ui/BottomSheet'
import { getStockWithdrawals, WITHDRAW_REASONS, withdrawStock, type StockItem, type StockWithdrawal, type WithdrawReason } from '../data'
import { useI18n } from '../i18n/context'
import { proErrorMessage } from './errors'

/** 084: boxes leave the stock without a sale. Managers only (the server checks it too). */
export function WithdrawSheet({
  pharmacyId,
  item,
  expired,
  onClose,
  onDone,
}: {
  pharmacyId: string
  item: StockItem | null
  /** Expired boxes cannot leave this way: they are thrown away from the batches. */
  expired: number
  onClose: () => void
  onDone: (name: string, quantity: number, medicineId: string) => void
}) {
  const { t } = useI18n()
  return (
    <BottomSheet open={item !== null} onClose={onClose} title={item ? `${t.noCash.withdraw} — ${item.medicine.name}` : ''}>
      {item && (
        <WithdrawForm
          key={item.medicine_id}
          pharmacyId={pharmacyId}
          item={item}
          available={Math.max(0, item.quantity - expired)}
          onDone={onDone}
        />
      )}
    </BottomSheet>
  )
}

function WithdrawForm({
  pharmacyId,
  item,
  available,
  onDone,
}: {
  pharmacyId: string
  item: StockItem
  available: number
  onDone: (name: string, quantity: number, medicineId: string) => void
}) {
  const { t } = useI18n()
  const tn = t.noCash
  // One key per form: sent twice (slow network), recorded once.
  const [key] = useState(() => crypto.randomUUID())
  const [quantity, setQuantity] = useState('')
  const [reason, setReason] = useState<WithdrawReason | null>(null)
  const [note, setNote] = useState('')
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<string | null>(null)
  const n = /^\d+$/.test(quantity) ? Number(quantity) : 0
  const ready = n >= 1 && n <= available && reason !== null

  return (
    <Form
      onSubmit={async (e) => {
        e.preventDefault()
        if (!ready || busy) return
        setBusy(true)
        setError(null)
        try {
          const left = await withdrawStock(pharmacyId, { key, medicineId: item.medicine_id, quantity: n, reason, note: note.trim() })
          onDone(item.medicine.name, left, item.medicine_id)
        } catch (err) {
          setError(proErrorMessage(err, t))
          setBusy(false)
        }
      }}
      className="flex flex-col gap-3"
    >
      <p className="text-sm text-slate">{tn.withdrawIntro}</p>
      <TextField
        label={tn.quantity}
        inputMode="numeric"
        dir="ltr"
        required
        autoFocus
        value={quantity}
        onChange={(e) => setQuantity(e.target.value.replace(/\D/g, '').slice(0, 6))}
        hint={<Template text={tn.available} values={{ boxes: <Plural n={available} forms={t.sell.boxCount} /> }} />}
      />
      {n > available && <Alert kind="error">{t.pro.errors.insufficient_stock}</Alert>}
      <fieldset>
        <legend className="mb-1.5 text-sm font-medium">{tn.reason}</legend>
        {WITHDRAW_REASONS.map((code) => (
          <label key={code} className="flex min-h-11 items-center gap-2 text-sm">
            <input type="radio" name="withdraw-reason" className="size-5 shrink-0 accent-navy" checked={reason === code} onChange={() => setReason(code)} />
            {tn.withdrawReasons[code]}
          </label>
        ))}
      </fieldset>
      <TextField label={tn.note} maxLength={300} autoComplete="off" value={note} onChange={(e) => setNote(e.target.value)} />
      {error && <Alert kind="error">{error}</Alert>}
      <Button type="submit" loading={busy} disabled={!ready}>
        <PackageMinus size={18} aria-hidden="true" />
        {tn.recordWithdraw}
      </Button>
    </Form>
  )
}

/** The stock log of withdrawals: what, how many, why, who, when. */
export function WithdrawalLogButton({ pharmacyId }: { pharmacyId: string }) {
  const { t } = useI18n()
  const [open, setOpen] = useState(false)
  return (
    <>
      <Button type="button" variant="secondary" className="self-start" onClick={() => setOpen(true)}>
        <History size={18} aria-hidden="true" />
        {t.noCash.log}
      </Button>
      <BottomSheet open={open} onClose={() => setOpen(false)} title={t.noCash.log}>
        {open && <WithdrawalLog pharmacyId={pharmacyId} />}
      </BottomSheet>
    </>
  )
}

function WithdrawalLog({ pharmacyId }: { pharmacyId: string }) {
  const { t } = useI18n()
  const tn = t.noCash
  const [data, setData] = useState<{ total_count: number; rows: StockWithdrawal[] } | null>(null)
  const [error, setError] = useState<string | null>(null)
  // Read when the sheet opens.
  useEffect(() => {
    let active = true
    getStockWithdrawals(pharmacyId).then(
      (found) => active && setData(found),
      (e: unknown) => active && setError(proErrorMessage(e, t)),
    )
    return () => {
      active = false
    }
  }, [pharmacyId, t])

  if (error) return <Alert kind="error">{error}</Alert>
  if (!data) return <p className="text-sm text-slate">{t.common.loading}</p>
  if (data.rows.length === 0) return <p className="text-sm">{tn.logEmpty}</p>
  return (
    <div className="flex flex-col gap-2">
      <ul className="flex flex-col divide-y divide-edge rounded-control border border-edge">
        {data.rows.map((w) => (
          <li key={w.id} className="flex flex-col gap-0.5 px-3 py-2 text-sm">
            <span className="flex items-baseline justify-between gap-3">
              <bdi className="font-bold break-words">{w.name}</bdi>
              <span className="shrink-0 font-bold">
                <Plural n={w.quantity} forms={t.sell.boxCount} />
              </span>
            </span>
            <span>
              {tn.withdrawReasons[w.reason]}
              {w.note && (
                <>
                  {' · '}
                  <bdi>{w.note}</bdi>
                </>
              )}
            </span>
            <span className="text-slate">
              <DateText day={w.at.slice(0, 10)} /> · <TimeOfDay iso={w.at} />
              {w.by && (
                <>
                  {' · '}
                  <bdi>{w.by}</bdi>
                </>
              )}
            </span>
          </li>
        ))}
      </ul>
      {data.total_count > data.rows.length && (
        <p className="text-sm text-slate">
          <Template text={tn.logShown} values={{ shown: <Num value={data.rows.length} />, total: <Num value={data.total_count} /> }} />
        </p>
      )}
    </div>
  )
}
