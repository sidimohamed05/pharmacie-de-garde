import { PackageMinus, CalendarClock, CalendarOff, CircleX, FileUp, LoaderCircle, Minus, PackagePlus, Pencil, Plus, ScanBarcode, Search, ShoppingCart, Tag as TagIcon, Trash2, TriangleAlert } from 'lucide-react'
import { useDeferredValue, useEffect, useMemo, useRef, useState, type FormEvent } from 'react'
import { Link, useNavigate } from 'react-router'
import { Alert, Button, Form, TextField } from '../components/Form'
import { BottomSheet } from '../components/ui/BottomSheet'
import { BarcodeInput } from './BarcodeInput'
import { scanNote } from './boxScan'
import { StockScanButton, StockScanSheet } from './StockScan'
import { Ltr, Num, Price } from '../components/Numbers'
import { Plural, Template } from '../components/Template'
import { useAuth } from '../auth/context'
import { useI18n } from '../i18n/context'
import { fold, searchText } from '../lib/search'
import {
  addMedicine,
  addStockBatch,
  adjustStock,
  findSimilarMedicines,
  getPharmacyCatalog,
  getPriceMemory,
  getStockCosts,
  getStock,
  getStockExpirySummary,
  peekPharmacyCatalog,
  peekStockSnapshot,
  stockSnapshotKeeper,
  getUnnamedItems,
  linkBarcode,
  removeFromStock,
  setSalePrice,
  setStock as setStockQuantity,
  subscribeStock,
  type CatalogMedicine,
  type ExpirySummary,
  type PriceMemory,
  type SimilarMedicine,
  type StockItem,
} from '../data'
import { settle } from '../lib/settle'
import { proErrorMessage } from './errors'
import { LOW_STOCK_THRESHOLD } from './stockLevels'
import { costOk, parseCost, parsePrice, priceText } from './price'
import { PriceTrio, priceChangeNotice } from './PriceTrio'
import { MedicineSuggestBox } from './MedicineSuggestBox'
import { useMembership } from './membership'
import { BatchesSheet } from './BatchesSheet'
import { WithdrawalLogButton, WithdrawSheet } from './Withdrawals'
import { ExpiryField } from './ExpiryField'
import { ExpiryDate } from './ExpiryDate'
import { UnnamedForm } from './UnnamedForm'
import { StockAlertExportButton } from './StockAlertExportButton'
import { PriceHint } from './purchases/PriceHint'
import { stockInPath } from './purchases/stockIn'
import { StockInLink } from './purchases/StockInLink'
import { expiryProblem } from '../lib/expiry'

/** At or below this quantity a medicine is shown as "low". */
export { LOW_STOCK_THRESHOLD } from './stockLevels'
const MAX_QUANTITY = 100000
/** Stock rows shown at once; « show more » adds as many. */
const STOCK_PAGE = 50

type Medicine = CatalogMedicine
export type StockFilter = 'all' | 'low' | 'out' | 'noprice' | 'unnamed'
type Filter = StockFilter

// Errors are logged by the data layer.
const fetchCatalog = (pharmacyId: string): Promise<Medicine[]> => getPharmacyCatalog(pharmacyId).catch(() => peekPharmacyCatalog(pharmacyId))

function levelOf(quantity: number): 'out' | 'low' | 'ok' {
  if (quantity <= 0) return 'out'
  if (quantity <= LOW_STOCK_THRESHOLD) return 'low'
  return 'ok'
}

/** Default order: in stock, then « low », then « out » (by name inside each: the list comes sorted). */
const LEVEL_ORDER = { ok: 0, low: 1, out: 2 }

/** Stock status: word + icon, never color alone. Nothing shown when the stock is fine. */
function StockBadge({ quantity }: { quantity: number }) {
  const { t } = useI18n()
  const level = levelOf(quantity)
  if (level === 'ok') return null
  const Icon = level === 'out' ? CircleX : TriangleAlert
  return (
    <span className={`inline-flex items-center gap-1 text-xs font-medium ${level === 'out' ? 'text-danger' : 'text-warn-ink'}`}>
      <Icon size={14} aria-hidden="true" />
      {level === 'out' ? t.pro.stock.out : t.pro.stock.low}
    </span>
  )
}

function MedicineLabel({ m }: { m: Medicine }) {
  return (
    <span className="flex min-w-0 flex-col items-start">
      <bdi dir="auto" className="max-w-full font-medium leading-snug break-words">
        {m.name}
        {m.form && <span className="font-normal text-slate"> · {m.form}</span>}
      </bdi>
      {(m.dci || m.holder) && (
        <bdi dir="ltr" className="max-w-full text-sm leading-snug break-words text-slate">
          {[m.dci, m.holder].filter(Boolean).join(' · ')}
        </bdi>
      )}
    </span>
  )
}

const qtyInputClass =
  'h-10 w-20 rounded-control border border-edge bg-white px-2 text-center tabular-nums disabled:opacity-50 focus-visible:border-navy focus-visible:outline-2 focus-visible:outline-offset-0 focus-visible:outline-navy'
const iconButtonClass =
  'flex size-10 shrink-0 items-center justify-center rounded-control border border-edge bg-white text-navy hover:border-teal hover:bg-teal-soft disabled:cursor-not-allowed disabled:opacity-50'

function parseQuantity(text: string): number | null {
  if (!/^\d+$/.test(text.trim())) return null
  const n = Number(text.trim())
  return n <= MAX_QUANTITY ? n : null
}

/**
 * Under a stock row: what the dates say. Red + icon when boxes have expired (never sold, not shown to
 * citizens), amber + icon when some expire within 3 months, else only a quiet link. Opens the batches.
 */
function ExpiryLine({ summary, quantity, onOpen, name, disabled }: { summary: ExpirySummary | undefined; quantity: number; onOpen: () => void; name: string; disabled: boolean }) {
  const { t } = useI18n()
  const tx = t.expiry
  const expired = summary?.expired ?? 0
  const soon = summary?.soon ?? 0
  const undated = Math.max(0, quantity - (summary?.dated ?? 0))
  const tone = expired > 0 ? 'text-danger' : soon > 0 ? 'text-warn-ink' : 'text-slate'
  const Icon = expired > 0 ? CircleX : soon > 0 ? TriangleAlert : CalendarClock
  return (
    <button
      type="button"
      onClick={onOpen}
      disabled={disabled}
      aria-label={`${tx.manage} — ${name}`}
      className={`-my-1 inline-flex min-h-8 flex-wrap items-center gap-x-2 gap-y-0.5 rounded-control px-1 text-xs font-medium hover:bg-teal-soft disabled:opacity-60 focus-visible:outline-2 focus-visible:outline-teal ${tone}`}
    >
      <Icon size={14} aria-hidden="true" />
      {expired > 0 ? (
        <Template text={tx.expiredBoxes} values={{ boxes: <Num value={expired} /> }} />
      ) : soon > 0 ? (
        <Template text={tx.soonBoxes} values={{ boxes: <Num value={soon} /> }} />
      ) : (
        tx.manage
      )}
      {summary?.next_expiry && expired === 0 && (
        <span className="font-normal text-slate">
          <Template text={tx.nextDate} values={{ date: <ExpiryDate day={summary.next_expiry} /> }} />
        </span>
      )}
      {undated > 0 && (
        <span className="inline-flex items-center gap-1 rounded-full bg-mist px-2 py-0.5 text-slate">
          <CalendarOff size={12} aria-hidden="true" />
          {tx.undated}
        </span>
      )}
    </button>
  )
}

/** Owner row control: − / number (typed directly, saved on Enter or blur) / +. */
function QuantityControl({
  item,
  busy,
  locked,
  onAdjust,
  onSet,
  onAddBatch,
}: {
  item: StockItem
  busy: boolean
  /** The quantity shown is not yet confirmed by the server: nothing can be changed. */
  locked: boolean
  onAdjust: (delta: number) => void
  onSet: (quantity: number) => void
  /** « + » opens the new-batch form, where the expiry date can be entered (optional). */
  onAddBatch: () => void
}) {
  const { t } = useI18n()
  const [draft, setDraft] = useState<string | null>(null)
  const name = item.medicine.name

  const commit = () => {
    if (draft === null) return
    const n = parseQuantity(draft)
    setDraft(null)
    if (n !== null && n !== item.quantity) onSet(n)
  }

  return (
    <div dir="ltr" className="flex items-center gap-1">
      <button
        type="button"
        className={iconButtonClass}
        aria-label={`${t.pro.stock.decrease} — ${name}`}
        disabled={busy || locked || item.quantity <= 0}
        onClick={() => onAdjust(-1)}
      >
        <Minus size={18} aria-hidden="true" />
      </button>
      <input
        type="text"
        inputMode="numeric"
        aria-label={`${t.pro.stock.quantity} — ${name}`}
        className={qtyInputClass}
        disabled={locked}
        value={draft ?? String(item.quantity)}
        onFocus={(e) => e.target.select()}
        onChange={(e) => setDraft(e.target.value.replace(/\D/g, '').slice(0, 6))}
        onBlur={commit}
        onKeyDown={(e) => {
          if (e.key === 'Enter') e.currentTarget.blur()
          if (e.key === 'Escape') {
            setDraft(null)
            e.currentTarget.blur()
          }
        }}
      />
      <button
        type="button"
        className={iconButtonClass}
        aria-label={`${t.expiry.addBatch} — ${name}`}
        title={t.expiry.addBatch}
        disabled={busy || locked || item.quantity >= MAX_QUANTITY}
        onClick={onAddBatch}
      >
        <Plus size={18} aria-hidden="true" />
      </button>
    </div>
  )
}

type AddResult = string | null // error message, or null when done
/** Boxes already on the shelf: no supplier, no money. A purchase goes through « إدخال بضاعة ». */
type AddInput = { quantity: number; barcode: string; price: number; expiresOn: string; batchNo: string; cost?: number }

/** Step 2 of « Add a medicine »: the chosen reference medicine, its quantity and (optionally) its barcode. */
function ChosenMedicineForm({
  pharmacyId,
  medicine,
  onAdd,
  onBack,
}: {
  pharmacyId: string
  medicine: Medicine
  onAdd: (input: AddInput) => Promise<AddResult>
  onBack: () => void
}) {
  const { t } = useI18n()
  const [quantity, setQuantity] = useState('')
  const [expiresOn, setExpiresOn] = useState('')
  const [batchNo, setBatchNo] = useState('')
  // The sale price is the pharmacy's own: never pre-filled with the registry price (shown under the field as a comparison).
  const [price, setPrice] = useState('')
  const [cost, setCost] = useState('')
  const [barcode, setBarcode] = useState('')
  const [scanned, setScanned] = useState<string | null>(null)
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<string | null>(null)
  const [memory, setMemory] = useState<PriceMemory>()

  useEffect(() => {
    let active = true
    getPriceMemory(pharmacyId, [medicine.id], null)
      .then((m) => active && setMemory(m[medicine.id]))
      .catch(() => undefined)
    return () => {
      active = false
    }
  }, [pharmacyId, medicine.id])

  const submit = async (event: FormEvent) => {
    event.preventDefault()
    const n = parseQuantity(quantity)
    const p = parsePrice(price)
    if (n === null || n < 1 || p === null || expiryProblem(expiresOn) !== null || !costOk(cost)) return
    setBusy(true)
    setError(await onAdd({ quantity: n, barcode: barcode.trim(), price: p, expiresOn, batchNo: batchNo.trim(), ...(parseCost(cost) ? { cost: parseCost(cost)! } : {}) }))
    setBusy(false)
  }

  return (
    <Form onSubmit={submit} className="flex flex-col gap-3">
      <div className="flex items-center justify-between gap-3 rounded-control border border-teal bg-teal-soft p-3">
        <MedicineLabel m={medicine} />
        <button type="button" className="min-h-11 shrink-0 text-sm text-navy underline" onClick={onBack}>
          {t.pro.stock.change}
        </button>
      </div>
      <StockInLink to={stockInPath({ medicineId: medicine.id })} />
      <h3 className="font-semibold">{t.pro.stock.onShelfTitle}</h3>
      <TextField
        label={t.pro.stock.quantity}
        inputMode="numeric"
        dir="ltr"
        required
        autoFocus
        value={quantity}
        onChange={(e) => setQuantity(e.target.value.replace(/\D/g, '').slice(0, 6))}
      />
      <ExpiryField value={expiresOn} onChange={setExpiresOn} />
      <TextField label={t.expiry.batchNo} dir="ltr" maxLength={40} value={batchNo} onChange={(e) => setBatchNo(e.target.value)} hint={t.expiry.batchNoHint} />
      <PriceTrio sale={price} onSale={setPrice} cost={cost} onCost={setCost} official={medicine.official_price} />
      <PriceHint memory={memory} onUse={(unitCost) => setCost(String(unitCost))} />
      {!medicine.barcode && (
        <BarcodeInput
          value={barcode}
          onChange={setBarcode}
          hint={t.pro.stock.barcodeHint}
          onScanned={(info) => {
            if (info.expiry) setExpiresOn(info.expiry)
            if (info.lot) setBatchNo(info.lot)
            setScanned(scanNote(t, info))
          }}
        />
      )}
      {scanned && <Alert kind="info">{scanned}</Alert>}
      {error && <Alert kind="error">{error}</Alert>}
      <Button
        type="submit"
        loading={busy}
        loadingLabel={t.pro.adding}
        disabled={(parseQuantity(quantity) ?? 0) < 1 || parsePrice(price) === null || expiryProblem(expiresOn) !== null || !costOk(cost)}
      >
        <PackagePlus size={18} aria-hidden="true" />
        {t.pro.stock.addToStock}
      </Button>
    </Form>
  )
}

/** Owner: add or change the barcode of a medicine already in stock (link_barcode: kept in this pharmacy). */
function BarcodeSheet({
  item,
  ownBarcode,
  onClose,
  onSave,
}: {
  item: StockItem | null
  ownBarcode: string | null
  onClose: () => void
  onSave: (medicineId: string, barcode: string) => Promise<AddResult>
}) {
  const { t } = useI18n()
  const [barcode, setBarcode] = useState('')
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<string | null>(null)
  const close = () => {
    setBarcode('')
    setError(null)
    onClose()
  }
  const shared = item?.medicine.barcode ?? null

  const submit = async (event: FormEvent) => {
    event.preventDefault()
    if (!item || !barcode.trim()) return
    setBusy(true)
    const failed = await onSave(item.medicine_id, barcode.trim())
    setBusy(false)
    if (failed === null) close()
    else setError(failed)
  }

  return (
    <BottomSheet open={item !== null} onClose={close} title={item ? t.pro.stock.barcodeTitle.replace('{name}', item.medicine.name) : ''}>
      {item &&
        (shared ? (
          <div className="flex flex-col gap-2">
            <p className="font-display text-lg font-extrabold">
              <Ltr>{shared}</Ltr>
            </p>
            <p className="text-sm text-slate">{t.pro.stock.barcodeShared}</p>
          </div>
        ) : (
          <Form onSubmit={submit} className="flex flex-col gap-3">
            {ownBarcode ? (
              <p className="text-sm">
                <span className="text-slate">{t.pro.stock.barcodeOwn}: </span>
                <Ltr className="font-semibold">{ownBarcode}</Ltr>
              </p>
            ) : (
              <p className="text-sm text-slate">{t.pro.stock.barcodeNone}</p>
            )}
            <BarcodeInput
              label={ownBarcode ? t.pro.stock.barcodeNew : t.pro.stock.barcode}
              value={barcode}
              onChange={setBarcode}
              hint={ownBarcode ? t.pro.stock.barcodeChangeNote : undefined}
            />
            {error && <Alert kind="error">{error}</Alert>}
            <Button type="submit" loading={busy} loadingLabel={t.presence.saving} disabled={!barcode.trim()}>
              <ScanBarcode size={18} aria-hidden="true" />
              {t.pro.stock.barcodeSave}
            </Button>
          </Form>
        ))}
    </BottomSheet>
  )
}

/** Owner: the sale price of a medicine in stock (027). Pre-filled with its price, else the official one. */
function PriceSheet({
  item,
  onClose,
  onSave,
}: {
  item: StockItem | null
  onClose: () => void
  onSave: (medicineId: string, price: number) => Promise<AddResult>
}) {
  const { t } = useI18n()
  return (
    <BottomSheet open={item !== null} onClose={onClose} title={item ? t.pro.stock.priceTitle.replace('{name}', item.medicine.name) : ''}>
      {item && <PriceForm key={item.medicine_id} item={item} onSave={onSave} onDone={onClose} />}
    </BottomSheet>
  )
}

function PriceForm({ item, onSave, onDone }: { item: StockItem; onSave: (medicineId: string, price: number) => Promise<AddResult>; onDone: () => void }) {
  const { t } = useI18n()
  const [price, setPrice] = useState(priceText(item.sale_price))
  // The purchase price and the percentage here only help work out the sale price: just the sale price is saved.
  const [cost, setCost] = useState('')
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<string | null>(null)
  const submit = async (event: FormEvent) => {
    event.preventDefault()
    const p = parsePrice(price)
    if (p === null || !costOk(cost)) return
    const notice = priceChangeNotice(item.sale_price, p, t.pro.stock.priceChangeConfirm)
    if (notice && !window.confirm(notice)) return
    setBusy(true)
    const failed = await onSave(item.medicine_id, p)
    setBusy(false)
    if (failed === null) onDone()
    else setError(failed)
  }
  return (
    <Form onSubmit={submit} className="flex flex-col gap-3">
      <PriceTrio sale={price} onSale={setPrice} cost={cost} onCost={setCost} official={item.medicine.official_price} autoFocusSale />
      {error && <Alert kind="error">{error}</Alert>}
      <Button type="submit" loading={busy} loadingLabel={t.presence.saving} disabled={parsePrice(price) === null || !costOk(cost)}>
        <TagIcon size={18} aria-hidden="true" />
        {t.pro.stock.priceSave}
      </Button>
    </Form>
  )
}

/** Sale price on a stock row: the price, or « no price » (word + icon). The owner taps it to change it. */
function PriceLabel({ item, onEdit, disabled }: { item: StockItem; onEdit?: () => void; disabled: boolean }) {
  const { t } = useI18n()
  const body =
    item.sale_price === null ? (
      <span className="inline-flex items-center gap-1 font-semibold text-warn-ink">
        <TriangleAlert size={14} aria-hidden="true" />
        {t.pro.stock.noPrice}
      </span>
    ) : (
      <span className="text-navy">
        <Price value={item.sale_price} />
      </span>
    )
  if (!onEdit) return <span className="text-xs">{body}</span>
  return (
    <button
      type="button"
      onClick={onEdit}
      disabled={disabled}
      aria-label={`${t.pro.stock.priceAction} — ${item.medicine.name}`}
      className="-my-1 inline-flex min-h-8 items-center gap-1.5 rounded-control px-1 text-xs hover:bg-teal-soft disabled:opacity-60 focus-visible:outline-2 focus-visible:outline-teal"
    >
      {body}
      <Pencil size={12} aria-hidden="true" className="text-slate" />
    </button>
  )
}

type AddStep = { kind: 'search' } | { kind: 'chosen'; medicine: Medicine } | { kind: 'new' }

/**
 * Owner: « Add a medicine » sheet. A free name field; the national registry only suggests (right name, barcode).
 * Pick a suggestion, or add what was typed (after « Did you mean…? », 026). Citizens see it at once.
 */
function AddMedicineSheet({
  pharmacyId,
  open,
  onClose,
  catalog,
  stockIds,
  onAdd,
  onCreate,
  findSimilar,
}: {
  pharmacyId: string
  open: boolean
  onClose: () => void
  catalog: Medicine[]
  stockIds: Set<string>
  onAdd: (medicineId: string, input: AddInput) => Promise<AddResult>
  onCreate: (input: NewMedicineInput) => Promise<AddResult>
  findSimilar: (name: string, form: string) => Promise<SimilarMedicine[]>
}) {
  const { t } = useI18n()
  const [step, setStep] = useState<AddStep>({ kind: 'search' })
  const [query, setQuery] = useState('')
  const text = query.trim()
  const close = () => {
    setStep({ kind: 'search' })
    setQuery('')
    onClose()
  }
  const done = (error: AddResult) => {
    if (error === null) close()
    return error
  }
  const navigate = useNavigate()
  // A new name that was bought: « Did you mean…? » first, as for one already on the shelf.
  const [similar, setSimilar] = useState<SimilarMedicine[] | null>(null)
  const [checking, setChecking] = useState(false)
  const [checkError, setCheckError] = useState<string | null>(null)
  const buyNew = async () => {
    setChecking(true)
    setCheckError(null)
    const found = await settle(findSimilar(text, ''))
    setChecking(false)
    if (found.error) return setCheckError(proErrorMessage(found.error, t))
    const list = found.data as SimilarMedicine[]
    if (list.length > 0) return setSimilar(list)
    navigate(stockInPath({ name: text }))
  }

  return (
    <BottomSheet open={open} onClose={close} title={step.kind === 'new' ? t.pro.stock.newMedicineTitle : t.pro.stock.addButton}>
      {/* Built only while open: the search index of the whole catalog is not prepared for a closed sheet. */}
      {!open ? null : similar ? (
        <SimilarList
          list={similar}
          onChoose={(medicine) => navigate(stockInPath({ medicineId: medicine.id }))}
          onCreateAnyway={() => navigate(stockInPath({ name: text }))}
          onEdit={() => setSimilar(null)}
          busy={false}
          error={null}
        />
      ) : step.kind === 'chosen' ? (
        <ChosenMedicineForm
          pharmacyId={pharmacyId}
          medicine={step.medicine}
          onAdd={async (input) => done(await onAdd(step.medicine.id, input))}
          onBack={() => setStep({ kind: 'search' })}
        />
      ) : step.kind === 'new' ? (
        <NewMedicineForm
          initialName={text}
          onCreate={async (input) => done(await onCreate(input))}
          onCancel={() => setStep({ kind: 'search' })}
          findSimilar={findSimilar}
          onChoose={(medicine) => setStep({ kind: 'chosen', medicine })}
        />
      ) : (
        <div className="flex flex-col gap-3">
          <MedicineSuggestBox
            pharmacyId={pharmacyId}
            items={catalog}
            stockIds={stockIds}
            disabledIds={stockIds}
            value={query}
            onChange={setQuery}
            onPick={(m) => setStep({ kind: 'chosen', medicine: m })}
            label={t.pro.stock.medicineName}
            placeholder={t.pro.stock.searchCatalogPlaceholder}
            hint={t.pro.stock.searchReferenceHint}
            noMatch={t.pro.stock.noReferenceMatch}
            renderEnd={(m) =>
              stockIds.has(m.id) ? (
                <span className="text-xs font-medium text-slate">{t.pro.stock.alreadyInStock}</span>
              ) : (
                <Plus size={18} aria-hidden="true" className="text-navy" />
              )
            }
          />
          {/* The registry only suggests: whatever is typed can be added as it is. */}
          <Button type="button" disabled={text.length < 2} onClick={() => setStep({ kind: 'new' })}>
            <PackagePlus size={18} aria-hidden="true" />
            {text.length < 2 ? t.pro.stock.addByName : <Template text={t.pro.stock.addNamed} values={{ name: <bdi>{text}</bdi> }} />}
          </Button>
          {text.length >= 2 && (
            <Button type="button" variant="secondary" loading={checking} onClick={() => void buyNew()}>
              <ShoppingCart size={18} aria-hidden="true" />
              <Template text={t.pro.stock.boughtNamed} values={{ name: <bdi>{text}</bdi> }} />
            </Button>
          )}
          {checkError && <Alert kind="error">{checkError}</Alert>}
        </div>
      )}
    </BottomSheet>
  )
}

type NewMedicineInput = { name: string; dci: string; form: string } & AddInput

/** « Did you mean…? »: close medicines, before a new one is created. */
function SimilarList({
  list,
  onChoose,
  onCreateAnyway,
  onEdit,
  busy,
  error,
}: {
  list: SimilarMedicine[]
  onChoose: (medicine: Medicine) => void
  onCreateAnyway: () => void
  onEdit: () => void
  busy: boolean
  error: string | null
}) {
  const { t } = useI18n()
  return (
    <div className="flex flex-col gap-3" aria-live="polite">
      <div>
        <h3 className="font-display text-lg font-extrabold">{t.pro.stock.didYouMean}</h3>
        <p className="text-sm text-slate">{t.pro.stock.didYouMeanText}</p>
      </div>
      <ul className="flex flex-col divide-y divide-edge rounded-control border border-edge">
        {list.map((m) => (
          <li key={m.id}>
            <button
              type="button"
              disabled={m.in_stock}
              className="flex min-h-12 w-full items-center justify-between gap-3 px-3 py-2 text-start hover:bg-teal-soft disabled:cursor-default disabled:hover:bg-transparent"
              onClick={() => onChoose(m)}
            >
              <MedicineLabel m={m} />
              {m.in_stock ? (
                <span className="shrink-0 text-xs font-medium text-slate">{t.pro.stock.alreadyInStock}</span>
              ) : (
                <span className="inline-flex shrink-0 items-center gap-1 text-sm font-semibold text-teal-dark">
                  <Plus size={16} aria-hidden="true" />
                  {t.pro.stock.useThis}
                </span>
              )}
            </button>
          </li>
        ))}
      </ul>
      {error && <Alert kind="error">{error}</Alert>}
      <div className="flex flex-wrap gap-2">
        <Button type="button" variant="secondary" loading={busy} loadingLabel={t.pro.adding} onClick={onCreateAnyway}>
          <PackagePlus size={18} aria-hidden="true" />
          {t.pro.stock.createAnyway}
        </Button>
        <Button type="button" variant="secondary" onClick={onEdit}>
          {t.pro.stock.back}
        </Button>
      </div>
    </div>
  )
}

/** Owner: medicine missing from the national reference. Checks « Did you mean…? » first. */
function NewMedicineForm({
  initialName,
  onCreate,
  onCancel,
  findSimilar,
  onChoose,
}: {
  initialName: string
  onCreate: (input: NewMedicineInput) => Promise<AddResult>
  onCancel: () => void
  findSimilar: (name: string, form: string) => Promise<SimilarMedicine[]>
  onChoose: (medicine: Medicine) => void
}) {
  const { t } = useI18n()
  const [error, setError] = useState<string | null>(null)
  const [name, setName] = useState(initialName)
  const [dci, setDci] = useState('')
  const [form, setForm] = useState('')
  const [barcode, setBarcode] = useState('')
  const [scanned, setScanned] = useState<string | null>(null)
  const [quantity, setQuantity] = useState('')
  const [price, setPrice] = useState('')
  const [expiresOn, setExpiresOn] = useState('')
  const [batchNo, setBatchNo] = useState('')
  const [cost, setCost] = useState('')
  const [busy, setBusy] = useState(false)
  const [similar, setSimilar] = useState<SimilarMedicine[] | null>(null)

  const create = async (n: number, p: number) => {
    setBusy(true)
    setError(await onCreate({ name, dci, form, barcode, quantity: n, price: p, expiresOn, batchNo: batchNo.trim(), ...(parseCost(cost) ? { cost: parseCost(cost)! } : {}) }))
    setBusy(false)
  }

  const submit = async (event: FormEvent) => {
    event.preventDefault()
    const n = parseQuantity(quantity)
    const p = parsePrice(price)
    if (n === null || n < 1 || p === null || expiryProblem(expiresOn) !== null || !costOk(cost)) return
    setBusy(true)
    setError(null)
    const found = await settle(findSimilar(name.trim(), form.trim()))
    setBusy(false)
    if (found.error) {
      setError(proErrorMessage(found.error, t))
      return
    }
    const list = found.data as SimilarMedicine[]
    if (list.length > 0) {
      setSimilar(list)
      return
    }
    await create(n, p)
  }

  if (similar) {
    return (
      <SimilarList
        list={similar}
        onChoose={onChoose}
        onCreateAnyway={() => {
          const n = parseQuantity(quantity)
          const p = parsePrice(price)
          if (n !== null && n >= 1 && p !== null) void create(n, p)
        }}
        onEdit={() => {
          setSimilar(null)
          setError(null)
        }}
        busy={busy}
        error={error}
      />
    )
  }

  return (
    <Form onSubmit={submit} className="flex flex-col gap-3">
      <p className="text-sm text-slate">{t.pro.stock.newMedicineNote}</p>
      <TextField label={t.pro.stock.medicineName} dir="ltr" required minLength={2} maxLength={200} value={name} onChange={(e) => setName(e.target.value)} hint={t.pro.stock.medicineNameHint} />
      <TextField label={t.pro.stock.dci} dir="ltr" value={dci} onChange={(e) => setDci(e.target.value)} hint={t.pro.stock.dciHint} />
      <TextField label={t.pro.stock.form} dir="ltr" value={form} onChange={(e) => setForm(e.target.value)} hint={t.pro.stock.formHint} />
      <BarcodeInput
        value={barcode}
        onChange={setBarcode}
        hint={t.pro.stock.barcodeHint}
        onScanned={(info) => {
          if (info.expiry) setExpiresOn(info.expiry)
          if (info.lot) setBatchNo(info.lot)
          setScanned(scanNote(t, info))
        }}
      />
      {scanned && <Alert kind="info">{scanned}</Alert>}
      <TextField
        label={t.pro.stock.quantity}
        dir="ltr"
        inputMode="numeric"
        required
        value={quantity}
        onChange={(e) => setQuantity(e.target.value.replace(/\D/g, '').slice(0, 6))}
      />
      <ExpiryField value={expiresOn} onChange={setExpiresOn} />
      <TextField label={t.expiry.batchNo} dir="ltr" maxLength={40} value={batchNo} onChange={(e) => setBatchNo(e.target.value)} hint={t.expiry.batchNoHint} />
      <PriceTrio sale={price} onSale={setPrice} cost={cost} onCost={setCost} />
      {error && <Alert kind="error">{error}</Alert>}
      <div className="flex flex-wrap gap-2">
        <Button
          type="submit"
          loading={busy}
          loadingLabel={t.pro.stock.checkingSimilar}
          disabled={(parseQuantity(quantity) ?? 0) < 1 || parsePrice(price) === null || expiryProblem(expiresOn) !== null || !costOk(cost)}
        >
          <PackagePlus size={18} aria-hidden="true" />
          {t.pro.stock.addToStock}
        </Button>
        <Button type="button" variant="secondary" onClick={onCancel}>
          {t.pro.stock.back}
        </Button>
      </div>
    </Form>
  )
}

type StockPanelProps = {
  pharmacyId: string
  canEdit: boolean
  /** Optional: filter kept by the parent (e.g. in the URL, so the summary can open "low"). */
  filter?: Filter
  onFilterChange?: (filter: Filter) => void
}

/** Stock tab. The owner edits; a worker only reads (sales come later, by barcode). */
export function StockPanel(props: StockPanelProps) {
  const { user } = useAuth()
  const cacheKey = `${user?.id}:${props.pharmacyId}:${props.canEdit}`
  // Another account, pharmacy or right starts from nothing.
  return <Stock key={cacheKey} cacheKey={cacheKey} {...props} />
}

function Stock({ cacheKey, pharmacyId, canEdit, filter: controlledFilter, onFilterChange }: StockPanelProps & { cacheKey: string }) {
  const role = useMembership().membership?.role
  // Managers and the viewer: the log is owner data (084).
  const seesLog = canEdit || role === 'viewer'
  const { t } = useI18n()
  // What the last visit showed appears at once; editing waits for the server's answer.
  const [kept] = useState(() => peekStockSnapshot(cacheKey))
  const [keep] = useState(() => stockSnapshotKeeper(cacheKey))
  const [fresh, setFresh] = useState(false)
  const [failed, setFailed] = useState(false)
  const readRef = useRef<() => Promise<void>>(() => Promise.resolve())
  const [items, setItems] = useState<StockItem[] | null>(kept?.items ?? null)
  // The catalog of the last visit shows at once; it is read again below.
  const [catalog, setCatalog] = useState<Medicine[]>(() => peekPharmacyCatalog(pharmacyId))
  const [query, setQuery] = useState('')
  const [localFilter, setLocalFilter] = useState<Filter>('all')
  const filter = controlledFilter ?? localFilter
  const setFilter = onFilterChange ?? setLocalFilter
  const [busyId, setBusyId] = useState<string | null>(null)
  const [error, setError] = useState<string | null>(null)
  const [notice, setNotice] = useState<string | null>(null)
  const [adding, setAdding] = useState(false)
  const [barcodeItem, setBarcodeItem] = useState<StockItem | null>(null)
  const [priceItem, setPriceItem] = useState<StockItem | null>(null)
  const [summary, setSummary] = useState<Map<string, ExpirySummary>>(kept?.summary ?? new Map())
  const [costs, setCosts] = useState<Map<string, number>>(kept?.costs ?? new Map())
  const [withdrawItem, setWithdrawItem] = useState<StockItem | null>(null)
  const [batchesItem, setBatchesItem] = useState<{ item: StockItem; adding: boolean; prefill?: { expiry: string | null; lot: string | null } } | null>(null)
  const [scanOpen, setScanOpen] = useState(false)
  const [unnamed, setUnnamed] = useState<Set<string>>(kept?.unnamed ?? new Set())

  useEffect(() => {
    let active = true
    let started = 0
    // An older read that answers after a newer one must not bring old data back.
    const newest = <V,>(apply: (value: V) => void) => {
      let applied = 0
      return (seq: number, value: V) => {
        if (!active || seq < applied) return
        applied = seq
        apply(value)
      }
    }
    const putItems = newest(setItems)
    const putSummary = newest(setSummary)
    const putCosts = newest(setCosts)
    const putUnnamed = newest(setUnnamed)
    const putState = newest((ok: boolean) => {
      setFresh(ok)
      setFailed(!ok)
    })
    // The four reads go together: none needs the answer of another. One that fails leaves what was shown.
    const read = async () => {
      const seq = ++started
      const nothing = () => undefined // logged by the data layer
      const list = getStock(pharmacyId).then(
        (value) => {
          putItems(seq, value)
          return true
        },
        () => {
          if (active) setItems((shown) => shown ?? [])
          return false
        },
      )
      const [ok] = await Promise.all([
        list,
        getStockExpirySummary(pharmacyId).then((value) => putSummary(seq, value), nothing),
        getStockCosts(pharmacyId).then((value) => putCosts(seq, value), nothing),
        getUnnamedItems(pharmacyId).then((value) => putUnnamed(seq, value), nothing), // a viewer is refused: none
      ])
      putState(seq, ok)
    }
    readRef.current = read
    void read()
    // Changes by another device (or a sale) appear live. A file import sends one event
    // per row: reload once when they stop arriving.
    let timer: ReturnType<typeof setTimeout> | undefined
    const unsubscribe = subscribeStock(pharmacyId, () => {
      clearTimeout(timer)
      timer = setTimeout(read, 400)
    })
    return () => {
      active = false
      clearTimeout(timer)
      unsubscribe()
    }
  }, [pharmacyId])

  useEffect(() => {
    if (fresh && items) keep({ items, summary, costs, unnamed })
  }, [fresh, items, summary, costs, unnamed, keep])

  // The reference catalog is large: read after the stock, so that it does not slow it down.
  const stockRead = fresh || failed
  useEffect(() => {
    if (!stockRead) return
    let active = true
    fetchCatalog(pharmacyId).then((list) => {
      if (active) setCatalog(list)
    })
    return () => {
      active = false
    }
  }, [pharmacyId, stockRead])

  const reload = () => readRef.current()

  const named = (medicineId: string, name: string) => {
    setItems((list) => list?.map((i) => (i.medicine_id === medicineId ? { ...i, medicine: { ...i.medicine, name } } : i)) ?? null)
    setUnnamed((ids) => new Set([...ids].filter((id) => id !== medicineId)))
    setNotice(t.pro.stock.named.replace('{name}', name))
  }

  const setQuantityLocally = (medicineId: string, quantity: number) =>
    setItems((list) => list?.map((i) => (i.medicine_id === medicineId ? { ...i, quantity } : i)) ?? null)

  const run = async <T,>(id: string, call: () => Promise<{ data: unknown; error: unknown }>): Promise<T | undefined> => {
    setBusyId(id)
    setError(null)
    setNotice(null)
    const { data, error } = await call()
    setBusyId(null)
    if (error) {
      setError(proErrorMessage(error, t))
      await reload()
      return undefined
    }
    return data as T
  }

  const adjust = async (medicineId: string, delta: number) => {
    const q = await run<number>(medicineId, () => settle(adjustStock(pharmacyId, medicineId, delta)))
    if (typeof q === 'number') setQuantityLocally(medicineId, q)
  }

  const setStock = async (medicineId: string, quantity: number) => {
    const q = await run<number>(medicineId, () => settle(setStockQuantity(pharmacyId, medicineId, quantity)))
    if (typeof q === 'number') setQuantityLocally(medicineId, q)
  }

  const remove = async (item: StockItem) => {
    if (!window.confirm(t.pro.stock.removeConfirm.replace('{name}', item.medicine.name))) return
    const res = await run<null>(item.medicine_id, () => settle(removeFromStock(pharmacyId, item.medicine_id).then(() => null)))
    if (res !== undefined) setItems((list) => list?.filter((i) => i.medicine_id !== item.medicine_id) ?? null)
  }

  const addFromCatalog = async (medicineId: string, input: AddInput): Promise<AddResult> => {
    setError(null)
    setNotice(null)
    // A new batch: quantity + expiry date (034).
    const added = await settle(addStockBatch(pharmacyId, medicineId, { quantity: input.quantity, expiresOn: input.expiresOn, batchNo: input.batchNo, price: input.price, cost: input.cost }))
    if (added.error) return proErrorMessage(added.error, t)
    const m = catalog.find((c) => c.id === medicineId)
    setNotice(t.pro.stock.addedNotice.replace('{name}', m?.name ?? ''))
    if (input.barcode) {
      // The medicine is in stock already: a refused barcode is reported on the page, not lost.
      const linked = await settle(linkBarcode(pharmacyId, medicineId, input.barcode))
      if (linked.error) setError(`${t.pro.stock.barcodeNotSaved} ${proErrorMessage(linked.error, t)}`)
      else setCatalog(await fetchCatalog(pharmacyId))
    }
    await reload()
    return null
  }

  const createMedicine = async (input: NewMedicineInput): Promise<AddResult> => {
    setError(null)
    setNotice(null)
    const created = await settle(addMedicine(pharmacyId, input))
    if (created.error) return proErrorMessage(created.error, t)
    const { name } = created.data as { id: string; name: string }
    setNotice(t.pro.stock.addedNotice.replace('{name}', name))
    setCatalog(await fetchCatalog(pharmacyId))
    await reload()
    return null
  }

  const saveBarcode = async (medicineId: string, barcode: string): Promise<AddResult> => {
    setError(null)
    setNotice(null)
    const linked = await settle(linkBarcode(pharmacyId, medicineId, barcode))
    if (linked.error) return proErrorMessage(linked.error, t)
    const m = items?.find((i) => i.medicine_id === medicineId)
    setNotice(t.pro.stock.barcodeSaved.replace('{name}', m?.medicine.name ?? ''))
    setCatalog(await fetchCatalog(pharmacyId))
    return null
  }

  const savePrice = async (medicineId: string, price: number): Promise<AddResult> => {
    setError(null)
    setNotice(null)
    const saved = await settle(setSalePrice(pharmacyId, medicineId, price))
    if (saved.error) return proErrorMessage(saved.error, t)
    const m = items?.find((i) => i.medicine_id === medicineId)
    setItems((list) => list?.map((i) => (i.medicine_id === medicineId ? { ...i, sale_price: saved.data } : i)) ?? null)
    setNotice(t.pro.stock.priceSaved.replace('{name}', m?.medicine.name ?? ''))
    return null
  }

  const stockIds = useMemo(() => new Set((items ?? []).map((i) => i.medicine_id)), [items])
  const counts = useMemo(() => {
    const list = items ?? []
    return {
      all: list.length,
      low: list.filter((i) => levelOf(i.quantity) === 'low').length,
      out: list.filter((i) => levelOf(i.quantity) === 'out').length,
      noprice: list.filter((i) => i.sale_price === null).length,
      unnamed: list.filter((i) => unnamed.has(i.medicine_id)).length,
    }
  }, [items, unnamed])
  // The stock list only has shared barcodes; the catalog also has the pharmacy's own.
  const barcodes = useMemo(() => new Map(catalog.map((m) => [m.id, m.barcode])), [catalog])
  const searched = useDeferredValue(query)
  // The text each row is searched in, prepared once per list rather than at every letter typed.
  const haystacks = useMemo(
    () =>
      new Map(
        (items ?? []).map((i) => [
          i.medicine_id,
          searchText([i.medicine.name, i.medicine.dci, i.medicine.form, i.medicine.barcode ?? barcodes.get(i.medicine_id)]),
        ]),
      ),
    [items, barcodes],
  )
  const needle = useMemo(() => fold(searched), [searched])
  const visible = useMemo(
    () =>
      (items ?? [])
        .filter(
          (i) =>
            (filter === 'all' ||
              (filter === 'noprice' ? i.sale_price === null : filter === 'unnamed' ? unnamed.has(i.medicine_id) : levelOf(i.quantity) === filter)) &&
            (needle === '' || haystacks.get(i.medicine_id)!.includes(needle)),
        )
        .sort((a, b) => LEVEL_ORDER[levelOf(a.quantity)] - LEVEL_ORDER[levelOf(b.quantity)]),
    [items, filter, needle, haystacks, unnamed],
  )
  // A big stock (after an import) is shown by pages: the rows have several controls each.
  const listKey = `${filter}|${searched}`
  const [paging, setPaging] = useState({ key: listKey, shown: STOCK_PAGE })
  const shown = paging.key === listKey ? paging.shown : STOCK_PAGE
  const page = visible.slice(0, shown)

  const filters: { key: Filter; label: string }[] = [
    { key: 'all', label: t.pro.stock.filterAll },
    { key: 'low', label: t.pro.stock.filterLow },
    { key: 'out', label: t.pro.stock.filterOut },
    // Shown while some medicines have no price (or while it is the chosen filter).
    ...(counts.noprice > 0 || filter === 'noprice' ? [{ key: 'noprice' as const, label: t.pro.stock.filterNoPrice }] : []),
    ...(counts.unnamed > 0 || filter === 'unnamed' ? [{ key: 'unnamed' as const, label: t.pro.stock.filterUnnamed }] : []),
  ]

  return (
    <div className="flex flex-col gap-4">
      {canEdit && (
        <section className="flex flex-wrap items-center gap-3 rounded-card border border-edge bg-white p-4">
          <p className="min-w-52 flex-1 text-sm">{t.pro.import.linkText}</p>
          <Link
            to="/pro/stock/import"
            className="inline-flex h-11 items-center gap-2 rounded-control border border-edge bg-white px-4 font-medium hover:border-teal hover:bg-teal-soft"
          >
            <FileUp size={18} aria-hidden="true" />
            {t.pro.import.linkButton}
          </Link>
        </section>
      )}

      {!canEdit && <Alert kind="info">{t.pro.stock.readOnly}</Alert>}
      {seesLog && <WithdrawalLogButton pharmacyId={pharmacyId} />}
      {filter === 'out' && <StockAlertExportButton pharmacyId={pharmacyId} />}
      {failed ? (
        <div className="flex flex-col items-start gap-2">
          <Alert kind="error">{t.pro.stock.updateFailed}</Alert>
          <Button type="button" variant="secondary" onClick={() => void reload()}>
            {t.pro.stock.updateRetry}
          </Button>
        </div>
      ) : (
        !fresh &&
        items !== null && (
          <p role="status" className="inline-flex items-center gap-2 rounded-card bg-warn-soft p-3 text-sm font-medium">
            <LoaderCircle size={18} aria-hidden="true" className="motion-safe:animate-spin" />
            {t.pro.stock.updating}
          </p>
        )
      )}
      {error && <Alert kind="error">{error}</Alert>}
      {notice && <Alert kind="success">{notice}</Alert>}
      {canEdit && counts.noprice > 0 && filter !== 'noprice' && (
        <section role="status" className="flex flex-wrap items-center gap-3 rounded-card bg-warn-soft p-4 text-warn-ink">
          <TriangleAlert size={20} aria-hidden="true" className="shrink-0" />
          <p className="min-w-48 flex-1 text-sm">
            <span className="font-bold">
              <Plural n={counts.noprice} forms={t.pro.stock.missingPrices} />
            </span>
            {' · '}
            {t.pro.stock.missingPricesText}
          </p>
          <Button type="button" variant="secondary" onClick={() => setFilter('noprice')}>
            {t.pro.stock.completePrices}
          </Button>
        </section>
      )}

      <section className="flex flex-col gap-3 rounded-card border border-edge bg-white p-4">
        <div className="flex flex-wrap items-center justify-between gap-2">
          <div className="flex items-baseline gap-2">
            <h2 className="text-sm font-semibold text-slate">{t.pro.stock.listTitle}</h2>
            {items && (
              <span className="text-sm text-slate">
                <Plural n={counts.all} forms={t.pro.stock.medicineCount} />
              </span>
            )}
          </div>
          {canEdit && (
            <div className="flex flex-wrap gap-2">
              <StockScanButton disabled={!fresh} onClick={() => setScanOpen(true)} />
              <Link to={stockInPath()} className="inline-flex h-11 items-center gap-2 rounded-control bg-navy px-4 font-bold text-white">
                <PackagePlus size={18} aria-hidden="true" />
                {t.purchases.stockIn}
              </Link>
              <Button type="button" variant="secondary" disabled={!fresh} onClick={() => setAdding(true)}>
                <Plus size={18} aria-hidden="true" />
                {t.pro.stock.addButton}
              </Button>
            </div>
          )}
        </div>

        <div className="relative">
          <Search size={18} aria-hidden="true" className="pointer-events-none absolute inset-y-0 start-3 my-auto text-slate" />
          <input
            type="search"
            aria-label={t.pro.stock.searchStock}
            placeholder={t.pro.stock.searchStock}
            className="h-11 w-full rounded-control border border-edge bg-white ps-10 pe-3 placeholder:text-slate focus-visible:border-navy focus-visible:outline-2 focus-visible:outline-offset-0 focus-visible:outline-navy"
            value={query}
            onChange={(e) => setQuery(e.target.value)}
          />
        </div>

        <div role="group" aria-label={t.pro.stock.filterLabel} className="flex flex-wrap gap-2">
          {filters.map((f) => (
            <button
              key={f.key}
              type="button"
              aria-pressed={filter === f.key}
              onClick={() => setFilter(f.key)}
              className={`inline-flex h-9 items-center gap-2 rounded-control border px-3 text-sm font-medium ${
                filter === f.key ? 'border-teal bg-teal-soft text-navy' : 'border-edge bg-white text-slate hover:border-teal'
              }`}
            >
              {f.label}
              <span className="tabular-nums">
                <Num value={counts[f.key]} />
              </span>
            </button>
          ))}
        </div>

        {filter === 'unnamed' && <p className="text-sm text-slate">{t.pro.stock.unnamedHint}</p>}

        {items === null ? (
          <p className="text-sm text-slate">{t.common.loading}</p>
        ) : items.length === 0 ? (
          <p className="text-sm text-slate">{canEdit ? t.pro.stock.emptyOwner : t.pro.stock.emptyWorker}</p>
        ) : visible.length === 0 ? (
          <p className="text-sm text-slate">{t.pro.stock.noMatch}</p>
        ) : (
          <ul className="flex flex-col divide-y divide-edge">
            {page.map((item) => (
              <li
                key={item.medicine_id}
                className="flex flex-col gap-2 py-3 sm:flex-row sm:items-center sm:justify-between sm:gap-4"
              >
                <div className="flex w-full min-w-0 flex-col items-start gap-1 sm:w-auto sm:flex-1">
                  <MedicineLabel m={item.medicine} />
                  <span className="flex flex-wrap items-center gap-x-3 gap-y-1">
                    <PriceLabel item={item} disabled={!fresh} onEdit={canEdit ? () => setPriceItem(item) : undefined} />
                    {costs.has(item.medicine_id) && (
                      <span className="text-xs text-slate">
                        <Template text={t.expiry.boughtAt} values={{ price: <Price value={costs.get(item.medicine_id)!} /> }} />
                      </span>
                    )}
                    <StockBadge quantity={item.quantity} />
                  </span>
                  <ExpiryLine disabled={!fresh} summary={summary.get(item.medicine_id)} quantity={item.quantity} onOpen={() => setBatchesItem({ item, adding: false })} name={item.medicine.name} />
                  {canEdit && fresh && filter === 'unnamed' && (
                    <UnnamedForm pharmacyId={pharmacyId} medicineId={item.medicine_id} label={item.medicine.name} onNamed={(name) => named(item.medicine_id, name)} />
                  )}
                </div>
                {canEdit ? (
                  <div className="flex items-center gap-2">
                    <QuantityControl
                      item={item}
                      busy={busyId === item.medicine_id}
                      locked={!fresh}
                      onAdjust={(d) => void adjust(item.medicine_id, d)}
                      onSet={(q) => void setStock(item.medicine_id, q)}
                      onAddBatch={() => setBatchesItem({ item, adding: true })}
                    />
                    <button
                      type="button"
                      className={iconButtonClass}
                      aria-label={`${t.pro.stock.barcodeAction} — ${item.medicine.name}`}
                      title={t.pro.stock.barcodeAction}
                      disabled={!fresh}
                      onClick={() => setBarcodeItem(item)}
                    >
                      <ScanBarcode size={18} aria-hidden="true" className={item.medicine.barcode ?? barcodes.get(item.medicine_id) ? 'text-teal-dark' : 'text-slate'} />
                    </button>
                    <button
                      type="button"
                      className={iconButtonClass}
                      aria-label={`${t.noCash.withdraw} — ${item.medicine.name}`}
                      title={t.noCash.withdraw}
                      disabled={!fresh || item.quantity === 0}
                      onClick={() => setWithdrawItem(item)}
                    >
                      <PackageMinus size={18} aria-hidden="true" className="text-slate" />
                    </button>
                    <button
                      type="button"
                      className={iconButtonClass}
                      aria-label={`${t.pro.stock.remove} — ${item.medicine.name}`}
                      title={t.pro.stock.remove}
                      disabled={!fresh || busyId === item.medicine_id}
                      onClick={() => void remove(item)}
                    >
                      <Trash2 size={18} aria-hidden="true" className="text-slate" />
                    </button>
                  </div>
                ) : (
                  <span className="text-lg font-semibold tabular-nums">
                    <Num value={item.quantity} />
                  </span>
                )}
              </li>
            ))}
          </ul>
        )}
        {visible.length > page.length && (
          <div className="flex flex-wrap items-center justify-between gap-2 border-t border-edge pt-3">
            <span className="text-sm text-slate">
              <Template text={t.pro.stock.shownOf} values={{ shown: <Num value={page.length} />, total: <Num value={visible.length} /> }} />
            </span>
            <Button type="button" variant="secondary" onClick={() => setPaging({ key: listKey, shown: shown + STOCK_PAGE })}>
              {t.pro.stock.showMore}
            </Button>
          </div>
        )}
      </section>

      {canEdit && (
        <AddMedicineSheet
          pharmacyId={pharmacyId}
          open={adding}
          onClose={() => setAdding(false)}
          catalog={catalog}
          stockIds={stockIds}
          onAdd={addFromCatalog}
          onCreate={createMedicine}
          findSimilar={(name, form) => findSimilarMedicines(pharmacyId, name, form)}
        />
      )}
      {canEdit && (
        <BarcodeSheet
          item={barcodeItem}
          ownBarcode={barcodeItem ? (barcodes.get(barcodeItem.medicine_id) ?? null) : null}
          onClose={() => setBarcodeItem(null)}
          onSave={saveBarcode}
        />
      )}
      {canEdit && <PriceSheet item={priceItem} onClose={() => setPriceItem(null)} onSave={savePrice} />}
      {canEdit && (
        <StockScanSheet
          pharmacyId={pharmacyId}
          open={scanOpen}
          onClose={() => setScanOpen(false)}
          onFound={(medicine, info) => {
            setScanOpen(false)
            const found = items?.find((i) => i.medicine_id === medicine.id)
            if (found) {
              setNotice(null)
              setBatchesItem({ item: found, adding: true, prefill: { expiry: info.expiry, lot: info.lot } })
            } else {
              setNotice(t.barcodes.notInStock.replace('{name}', medicine.name))
            }
          }}
        />
      )}
      {canEdit && (
        <WithdrawSheet
          pharmacyId={pharmacyId}
          item={withdrawItem}
          expired={withdrawItem ? (summary.get(withdrawItem.medicine_id)?.expired ?? 0) : 0}
          onClose={() => setWithdrawItem(null)}
          onDone={(name, quantity, medicineId) => {
            setWithdrawItem(null)
            setQuantityLocally(medicineId, quantity)
            setNotice(t.noCash.withdrawn.replace('{name}', name))
            void reload()
          }}
        />
      )}
      <BatchesSheet
        key={batchesItem ? `${batchesItem.item.medicine_id}-${batchesItem.adding}-${batchesItem.prefill?.lot ?? ''}` : 'closed'}
        pharmacyId={pharmacyId}
        item={batchesItem?.item ?? null}
        canEdit={canEdit}
        startAdding={batchesItem?.adding ?? false}
        prefill={batchesItem?.prefill}
        cost={batchesItem ? costs.get(batchesItem.item.medicine_id) : undefined}
        onClose={() => setBatchesItem(null)}
        onChanged={(message) => {
          setNotice(message)
          void reload()
        }}
      />
    </div>
  )
}
