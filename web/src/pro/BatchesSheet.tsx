import { CalendarClock, PackagePlus, Trash2 } from 'lucide-react'
import { useCallback, useEffect, useState, type FormEvent } from 'react'
import { Alert, Button, Form, TextField } from '../components/Form'
import { Num } from '../components/Numbers'
import { Plural, Template } from '../components/Template'
import { BottomSheet } from '../components/ui/BottomSheet'
import { BoxScan } from './BoxScan'
import { addStockBatch, discardBatch, getMedicineBatches, type StockBatch, type StockItem } from '../data'
import { useI18n } from '../i18n/context'
import { settle } from '../lib/settle'
import { proErrorMessage } from './errors'
import { ExpiryDate, ExpiryStateLabel } from './ExpiryDate'
import { expiryProblem } from '../lib/expiry'
import { PriceTrio, priceChangeNotice } from './PriceTrio'
import { useMembership } from './membership'
import { ExpiryField } from './ExpiryField'
import { costOk, parseCost, parsePrice, priceText } from './price'

const MAX_QUANTITY = 100000

/**
 * The dated batches of one medicine in the stock: date, boxes, state; the owner receives a new batch
 * (quantity + date) or removes one (an expired batch, usually). The boxes without a date are what is
 * left of the total quantity. `startAdding`: opens on the new-batch form (the « + » of the stock row).
 */
export function BatchesSheet({
  pharmacyId,
  item,
  canEdit,
  startAdding,
  prefill,
  onClose,
  onChanged,
}: {
  pharmacyId: string
  item: StockItem | null
  canEdit: boolean
  startAdding: boolean
  /** Expiry and batch number read from a DataMatrix on the box: the new-batch form starts with them (editable). */
  prefill?: { expiry: string | null; lot: string | null }
  onClose: () => void
  /** The stock changed (a batch added or removed): the list behind the sheet reloads. */
  onChanged: (notice: string) => void
}) {
  const { t } = useI18n()
  return (
    <BottomSheet open={item !== null} onClose={onClose} title={item ? t.expiry.batchesTitle.replace('{name}', item.medicine.name) : ''}>
      {item && <BatchesBody key={item.medicine_id} pharmacyId={pharmacyId} item={item} canEdit={canEdit} startAdding={startAdding} prefill={prefill} onChanged={onChanged} />}
    </BottomSheet>
  )
}

function BatchesBody({
  pharmacyId,
  item,
  canEdit,
  startAdding,
  prefill,
  onChanged,
}: {
  pharmacyId: string
  item: StockItem
  canEdit: boolean
  startAdding: boolean
  prefill?: { expiry: string | null; lot: string | null }
  onChanged: (notice: string) => void
}) {
  const { t } = useI18n()
  const tx = t.expiry
  const [batches, setBatches] = useState<StockBatch[] | null>(null)
  const [total, setTotal] = useState(item.quantity)
  const [adding, setAdding] = useState(startAdding)
  const [busyId, setBusyId] = useState<number | null>(null)
  const [error, setError] = useState<string | null>(null)
  const isViewer = useMembership().membership?.role === 'viewer'

  const load = useCallback(async () => {
    const found = await settle(getMedicineBatches(pharmacyId, item.medicine_id))
    if (found.error) setError(proErrorMessage(found.error, t))
    else setBatches(found.data as StockBatch[])
  }, [pharmacyId, item.medicine_id, t])

  useEffect(() => {
    let active = true
    getMedicineBatches(pharmacyId, item.medicine_id).then(
      (list) => active && setBatches(list),
      (e: unknown) => active && setError(proErrorMessage(e, t)),
    )
    return () => {
      active = false
    }
  }, [pharmacyId, item.medicine_id, t])

  const dated = (batches ?? []).reduce((n, b) => n + b.quantity, 0)
  const undated = Math.max(0, total - dated)

  const discard = async (batch: StockBatch) => {
    if (!window.confirm(tx.discardConfirm.replace('{boxes}', String(batch.quantity)))) return
    setBusyId(batch.id)
    setError(null)
    const done = await settle(discardBatch(pharmacyId, batch.id))
    setBusyId(null)
    if (done.error) {
      setError(proErrorMessage(done.error, t))
      return
    }
    setTotal(done.data as number)
    await load()
    onChanged(tx.discarded)
  }

  const added = async (quantity: number, expiresOn: string, batchNo: string, cost: number | null, price: number | null): Promise<string | null> => {
    const notice = priceChangeNotice(item.sale_price, price, t.pro.stock.priceChangeConfirm)
    if (notice && !window.confirm(notice)) return null
    const saved = await settle(addStockBatch(pharmacyId, item.medicine_id, { quantity, expiresOn, batchNo, ...(cost !== null ? { cost } : {}), ...(price !== null ? { price } : {}) }))
    if (saved.error) return proErrorMessage(saved.error, t)
    setTotal(saved.data as number)
    setAdding(false)
    await load()
    onChanged(tx.batchAdded.replace('{name}', item.medicine.name))
    return null
  }

  return (
    <div className="flex flex-col gap-4">
      <p className="text-sm text-slate">{tx.batchesIntro}</p>
      {error && <Alert kind="error">{error}</Alert>}

      {batches === null ? (
        <p className="text-sm text-slate">{t.common.loading}</p>
      ) : (
        <>
          {batches.length === 0 ? (
            <p className="text-sm">{tx.noBatches}</p>
          ) : (
            <ul className="flex flex-col divide-y divide-edge rounded-control border border-edge">
              {batches.map((b) => (
                <li key={b.id} className={`flex items-center justify-between gap-3 px-3 py-2.5 ${b.state === 'expired' ? 'bg-danger-soft' : ''}`}>
                  <div className="flex min-w-0 flex-col items-start gap-0.5">
                    <span className="font-semibold">
                      <ExpiryDate day={b.expires_on} />
                    </span>
                    <span className="flex flex-wrap items-center gap-x-3 gap-y-0.5 text-sm text-slate">
                      <span className="tabular-nums">
                        <Plural n={b.quantity} forms={t.sell.boxCount} />
                      </span>
                      {b.batch_no && (
                        <bdi dir="ltr" className="text-xs">
                          {tx.batchLabel.replace('{no}', b.batch_no)}
                        </bdi>
                      )}
                    </span>
                    <ExpiryStateLabel state={b.state} />
                  </div>
                  {canEdit && (
                    <button
                      type="button"
                      disabled={busyId !== null}
                      onClick={() => void discard(b)}
                      aria-label={`${tx.discard} — ${b.quantity}`}
                      className="inline-flex min-h-11 shrink-0 items-center gap-1.5 rounded-control border border-edge bg-white px-3 text-sm font-medium text-navy hover:border-danger disabled:opacity-50"
                    >
                      <Trash2 size={16} aria-hidden="true" className="text-danger" />
                      {tx.discard}
                    </button>
                  )}
                </li>
              ))}
            </ul>
          )}
          {undated > 0 && (
            <p className="flex items-center gap-2 text-sm text-slate">
              <CalendarClock size={16} aria-hidden="true" />
              <Template text={tx.undatedBoxes} values={{ boxes: <Plural n={undated} forms={t.sell.boxCount} /> }} />
            </p>
          )}
          <p className="text-sm font-semibold">
            <Template text={t.expiry.totalBoxes} values={{ boxes: <Num value={total} /> }} />
          </p>
        </>
      )}

      {/* Receiving boxes: owner and worker (both enter the purchase and the sale price); a viewer never sees the form. */}
      {!isViewer &&
        (adding ? (
          <NewBatchForm pharmacyId={pharmacyId} medicineId={item.medicine_id} salePrice={item.sale_price} prefill={prefill} onSave={added} onCancel={() => setAdding(false)} />
        ) : (
          <Button type="button" variant="secondary" className="self-start" onClick={() => setAdding(true)}>
            <PackagePlus size={18} aria-hidden="true" />
            {tx.addBatch}
          </Button>
        ))}
    </div>
  )
}

function NewBatchForm({ pharmacyId, medicineId, salePrice, prefill, onSave, onCancel }: { pharmacyId: string; medicineId: string; salePrice: number | null; prefill?: { expiry: string | null; lot: string | null }; onSave: (quantity: number, expiresOn: string, batchNo: string, cost: number | null, price: number | null) => Promise<string | null>; onCancel: () => void }) {
  const { t } = useI18n()
  const tx = t.expiry
  const [quantity, setQuantity] = useState('')
  const [expiresOn, setExpiresOn] = useState(prefill?.expiry ?? '')
  const [batchNo, setBatchNo] = useState(prefill?.lot ?? '')
  const [cost, setCost] = useState('')
  const [price, setPrice] = useState(priceText(salePrice))
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<string | null>(null)
  const n = /^\d+$/.test(quantity) ? Number(quantity) : 0
  const ready = n >= 1 && n <= MAX_QUANTITY && expiryProblem(expiresOn) === null && costOk(cost) && (price.trim() === '' || parsePrice(price) !== null)

  const submit = async (event: FormEvent) => {
    event.preventDefault()
    if (!ready) return
    setBusy(true)
    setError(await onSave(n, expiresOn, batchNo.trim(), parseCost(cost), parsePrice(price)))
    setBusy(false)
  }

  return (
    <Form onSubmit={submit} className="flex flex-col gap-3 rounded-control border border-teal bg-teal-soft/40 p-3">
      <h3 className="font-semibold">{tx.receiveTitle}</h3>
      <TextField
        label={t.pro.stock.quantity}
        inputMode="numeric"
        dir="ltr"
        required
        autoFocus
        value={quantity}
        onChange={(e) => setQuantity(e.target.value.replace(/\D/g, '').slice(0, 6))}
      />
      <BoxScan
        pharmacyId={pharmacyId}
        medicineId={medicineId}
        onInfo={(info) => {
          if (info.expiry) setExpiresOn(info.expiry)
          if (info.lot) setBatchNo(info.lot)
        }}
      />
      <ExpiryField value={expiresOn} onChange={setExpiresOn} />
      <TextField label={tx.batchNo} dir="ltr" maxLength={40} value={batchNo} onChange={(e) => setBatchNo(e.target.value)} hint={tx.batchNoHint} />
      <PriceTrio sale={price} onSale={setPrice} cost={cost} onCost={setCost} requiredSale={false} />
      {error && <Alert kind="error">{error}</Alert>}
      <div className="flex flex-wrap gap-2">
        <Button type="submit" loading={busy} loadingLabel={t.pro.adding} disabled={!ready}>
          <PackagePlus size={18} aria-hidden="true" />
          {tx.saveBatch}
        </Button>
        <Button type="button" variant="secondary" onClick={onCancel}>
          {t.pro.stock.back}
        </Button>
      </div>
    </Form>
  )
}
