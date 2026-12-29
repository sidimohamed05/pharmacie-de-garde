import { PackagePlus, ScanBarcode, TriangleAlert, X } from 'lucide-react'
import { lazy, Suspense, useEffect, useMemo, useState } from 'react'
import { AmountEcho } from '../../components/AmountEcho'
import { Alert, Button, Form, TextField } from '../../components/Form'
import { DateText, Num, Price, TimeOfDay } from '../../components/Numbers'
import { Template } from '../../components/Template'
import { addSaleItem, getSellData, type PriceRefusal, type SellData, type SellItem, type Ticket } from '../../data'
import { useOnline } from '../../hooks/useOnline'
import { useI18n } from '../../i18n/context'
import { amountDraft } from '../../lib/amount'
import { normalizeBarcode, scanFeedback, unlockFeedback } from '../../sell/scan'
import { proErrorMessage } from '../errors'
import { MedicineSuggestBox } from '../MedicineSuggestBox'
import { parsePrice } from '../price'
import { SaleLocationNotice } from '../SaleLocationNotice'
import { useSaleLocation } from '../useSaleLocation'
import { Change } from './priceChange'
import { addedLine } from './priceDiff'
import { netTotal } from './returns'

// The camera library (zxing) loads only when the scanner opens.
const BarcodeScanner = lazy(() => import('../../sell/BarcodeScanner').then((m) => ({ default: m.BarcodeScanner })))

/** The lines added to a sale after it was made, newest first. */
export function AdditionHistory({ ticket }: { ticket: Ticket }) {
  const { t } = useI18n()
  return ticket.additions?.map((a) => (
    <div key={a.sale_id} className="flex items-start gap-2 text-sm text-slate">
      <PackagePlus size={16} aria-hidden="true" className="mt-0.5 shrink-0" />
      <div className="min-w-0">
        <p>
          <Template text={t.addItem.addedBy} values={{ name: <bdi>{a.by ?? t.transactions.deletedAccount}</bdi> }} />
          {' · '}
          <DateText day={new Date(a.at).toISOString().slice(0, 10)} /> · <TimeOfDay iso={a.at} />
          {a.closed_day && <span className="font-semibold text-warn-ink"> · {t.tickets.afterClosing}</span>}
        </p>
        <p className="flex flex-wrap gap-x-2">
          <span>
            <Num value={a.quantity} /> × <bdi>{a.name}</bdi> · <Price value={a.price} />
          </span>
          <Change from={a.old_total} to={a.new_total} />
        </p>
      </div>
    </div>
  ))
}

/** One more line on a sale: the medicine, then the boxes and the price of one, then the new total to confirm. */
export function AddItemForm({ pharmacyId, ticket, onDone }: { pharmacyId: string; ticket: Ticket; onDone: () => void }) {
  const { t } = useI18n()
  const ta = t.addItem
  const online = useOnline()
  // One key while the form is open: a lost answer and a second press add once.
  const [key] = useState(() => crypto.randomUUID())
  const [data, setData] = useState<SellData | null>(null)
  const [query, setQuery] = useState('')
  const [scanning, setScanning] = useState(false)
  const [item, setItem] = useState<SellItem | null>(null)
  const [boxes, setBoxes] = useState('1')
  const [text, setText] = useState('')
  const [closed, setClosed] = useState(ticket.day_closed ?? false)
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<string | null>(null)
  // 059: where selling needs the position, adding boxes to a sale needs it too.
  const where = useSaleLocation(pharmacyId, data?.location)

  const cancelled = ticket.lines.every((l) => (l.returned_quantity ?? 0) >= l.quantity)
  const refusal: PriceRefusal | 'sale_cancelled' | null = ticket.price_refusal ?? (cancelled ? 'sale_cancelled' : null)

  useEffect(() => {
    let active = true
    if (!refusal) {
      getSellData(pharmacyId).then(
        (next) => active && setData(next),
        (e: unknown) => active && setError(proErrorMessage(e, t)),
      )
    }
    return () => {
      active = false
    }
  }, [pharmacyId, refusal, t])

  const medicines = useMemo(
    () => (data?.items ?? []).map((i) => ({ id: i.medicine_id, name: i.name, dci: i.dci, form: i.form, barcode: null })),
    [data],
  )
  const byId = useMemo(() => new Map((data?.items ?? []).map((i) => [i.medicine_id, i])), [data])
  const stockIds = useMemo(() => new Set(byId.keys()), [byId])

  if (refusal) return <Alert kind="info">{proErrorMessage({ message: refusal }, t)}</Alert>

  const pick = (next: SellItem) => {
    setScanning(false)
    setQuery('')
    if (next.quantity <= 0) return setError(t.sell.outOfStock)
    setError(null)
    setItem(next)
    setBoxes('1')
    setText(next.sale_price === null ? '' : String(next.sale_price))
  }
  const lookUp = (raw: string) => {
    const code = normalizeBarcode(raw)
    const found = data?.items.find((i) => i.barcodes.some((c) => normalizeBarcode(c) === code))
    if (found) return pick(found)
    setScanning(false)
    setError(ta.unknown)
  }

  const quantity = /^\d{1,3}$/.test(boxes) ? Number(boxes) : 0
  const price = parsePrice(text)
  const tooMany = item !== null && quantity > item.quantity
  const ready = item !== null && quantity >= 1 && quantity <= 100 && !tooMany && price !== null && price > 0
  const added = ready ? addedLine(netTotal(ticket), quantity, price) : null
  const onCredit = ticket.payments.some((p) => p.method === 'credit')

  const submit = async () => {
    if (!ready || busy) return
    if (!navigator.onLine) return setError(t.returns.needsConnection)
    setBusy(true)
    setError(null)
    const at = await where.check()
    if (!at.ok) return setBusy(false)
    try {
      await addSaleItem(pharmacyId, {
        key,
        ticketId: ticket.id,
        medicineId: item.medicine_id,
        quantity,
        unitPrice: price,
        confirmClosed: closed,
        location: at.location,
        device: at.device,
      })
      onDone()
    } catch (e) {
      // Closed since the list was read: warn, and the next press confirms.
      if ((e as Error).message === 'day_closed_confirm') setClosed(true)
      else if (!where.refused(e)) setError(proErrorMessage(e, t))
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
          {t.priceChange.closedWarning}
        </p>
      )}
      {!online && <Alert kind="error">{t.returns.needsConnection}</Alert>}
      <SaleLocationNotice rule={data?.location} state={where} />
      {!data && !error && <p role="status">{t.common.loading}</p>}
      {data && !item && (
        <>
          <MedicineSuggestBox
            pharmacyId={pharmacyId}
            items={medicines}
            stockIds={stockIds}
            value={query}
            onChange={setQuery}
            onPick={(m) => {
              const found = byId.get(m.id)
              if (found) pick(found)
            }}
            label={ta.search}
            placeholder={t.cart.searchPlaceholder}
            autoFocus
            onSubmitText={(value) => {
              // A USB reader types the code and presses Enter.
              if (!/^\d{6,}$/.test(value.trim())) return false
              lookUp(value)
              return true
            }}
            end={
              <button
                type="button"
                aria-pressed={scanning}
                aria-label={scanning ? t.pro.stock.stopScan : t.pro.stock.scanWithCamera}
                onClick={() => {
                  unlockFeedback()
                  setScanning((s) => !s)
                }}
                className="flex size-11 items-center justify-center rounded-control bg-navy text-white"
              >
                {scanning ? <X size={20} aria-hidden="true" /> : <ScanBarcode size={20} aria-hidden="true" />}
              </button>
            }
          />
          {scanning && (
            <Suspense fallback={<p role="status">{t.common.loading}</p>}>
              <BarcodeScanner
                onScan={(code) => {
                  scanFeedback()
                  lookUp(code)
                }}
              />
            </Suspense>
          )}
        </>
      )}
      {item && (
        <>
          <div className="flex flex-wrap items-center justify-between gap-2 rounded-control border-2 border-navy p-2">
            <bdi className="min-w-0 font-semibold break-words">
              {item.name}
              {item.form && <span className="font-normal text-slate"> · {item.form}</span>}
            </bdi>
            <Button type="button" variant="secondary" onClick={() => setItem(null)}>
              {ta.change}
            </Button>
          </div>
          <TextField label={ta.quantity} inputMode="numeric" dir="ltr" autoComplete="off" value={boxes} onChange={(e) => setBoxes(e.target.value.replace(/\D/g, '').slice(0, 3))} />
          {tooMany && <Alert kind="error">{t.pro.errors.insufficient_stock}</Alert>}
          <TextField label={ta.price} inputMode="decimal" dir="ltr" autoComplete="off" value={text} onChange={(e) => setText(amountDraft(e.target.value))} hint={<AmountEcho text={text} />} />
        </>
      )}
      {added && item && (
        <dl role="status" className="flex flex-col gap-1 rounded-control bg-mist p-3">
          <div className="flex flex-wrap justify-between gap-2">
            <dt>{ta.medicine}</dt>
            <dd>
              <Num value={quantity} /> × <bdi>{item.name}</bdi> · <Price value={price!} /> = <Price value={added.amount} />
            </dd>
          </div>
          <div className="flex flex-wrap justify-between gap-2 font-bold">
            <dt>{ta.newTotal}</dt>
            <dd>
              <Change from={netTotal(ticket)} to={added.total} />
            </dd>
          </div>
          <p className="text-sm font-semibold text-warn-ink">{onCredit ? t.priceChange.debtFollows : t.priceChange.collect}</p>
        </dl>
      )}
      {error && <Alert kind="error">{error}</Alert>}
      <Button type="submit" loading={busy} loadingLabel={t.common.loading} disabled={!ready || !online}>
        {ta.confirm}
      </Button>
    </Form>
  )
}
