import { BadgeCheck, ChevronDown, CircleCheck, FileSpreadsheet, PackagePlus, Plus, Save, ScanBarcode, Send, Trash2, TriangleAlert, X } from 'lucide-react'
import { lazy, Suspense, useCallback, useEffect, useLayoutEffect, useMemo, useRef, useState } from 'react'
import { useBlocker, useNavigate } from 'react-router'
import { AmountEcho } from '../../components/AmountEcho'
import { Alert, Button, Form, TextField } from '../../components/Form'
import { DateText, Money } from '../../components/Numbers'
import { Plural } from '../../components/Template'
import { BottomSheet } from '../../components/ui/BottomSheet'
import { Chip, ChipRow } from '../../components/ui/Chip'
import {
  approvePurchase,
  deletePurchaseDraft,
  getInternalInvoiceRef,
  getInvoiceFiles,
  getPriceMemory,
  identifyBarcode,
  isResolved,
  removeInvoiceFiles,
  savePurchaseDraft,
  type CatalogMedicine,
  type PriceMemory,
  type Purchase,
  type PurchaseDraft,
  type PurchaseRights,
  type PurchaseTerms,
  type Supplier,
} from '../../data'
import { useI18n } from '../../i18n/context'
import { amountDraft, parseAmount } from '../../lib/amount'
import { addDays, nouakchottToday } from '../../lib/days'
import { parseScan } from '../../sell/gs1'
import { couldBeCode, isValidBarcode, scanFeedback, startsAsCode, unlockFeedback } from '../../sell/scan'
import { parseCost, parsePrice } from '../price'
import { usePricingRules } from '../pricingRules'
import { proErrorMessage } from '../errors'
import { MedicineSuggestBox } from '../MedicineSuggestBox'
import { useMethods } from '../sales/methods'
import { invoiceTotals, lineDiscount, parseFree, unitCostOf } from './calc'
import { ImportLines, MAX_LINES } from './ImportLines'
import { InvoicePhotos } from './InvoicePhotos'
import { InvoiceLines } from './InvoiceLines'
import { boxesOf, figuresOf, grossOf, linesOf, mergeLines, newLine, toServer, withoutCost, withRule, type EditLine } from './lines'
import { MethodChoice } from './MethodChoice'
import { AddSupplier } from './AddSupplier'
import { cashSupplierId, findCashSupplier } from './cashSupplier'
import type { StockInStart } from './stockIn'

const BarcodeScanner = lazy(() => import('../../sell/BarcodeScanner').then((m) => ({ default: m.BarcodeScanner })))

const card = 'flex flex-col gap-3 rounded-card border border-edge bg-white p-4'
const selectClass =
  'h-11 w-full rounded-control border border-edge bg-white px-3 text-navy focus-visible:border-navy focus-visible:outline-2 focus-visible:outline-offset-0 focus-visible:outline-navy'

type Head = { supplierId: string; ref: string; date: string; terms: PurchaseTerms; dueDate: string; discount: string; note: string; reference: string }
/** What a scan said about a code the app cannot name: the next line takes it. */
type Pending = { barcode: string; expiry: string; lot: string }

const headOf = (p: Purchase | null, supplierId: string): Head => ({
  supplierId: p?.supplier_id ?? supplierId,
  ref: p?.ref ?? '',
  date: p?.date ?? nouakchottToday(),
  terms: p?.terms ?? 'cash',
  dueDate: p?.due_date ?? '',
  discount: p?.discount ? String(p.discount) : '',
  note: p?.note ?? '',
  reference: p?.reference ?? '',
})

/** The supplier's delay, else 30 days. */
const dueAfter = (supplier: Supplier | undefined, date: string) => addDays(date || nouakchottToday(), supplier?.credit_days ?? 30)

/** The supplier's usual terms, on a new invoice. */
function termsOf(supplier: Supplier | undefined, date: string): Partial<Head> {
  if (!supplier) return {}
  return { terms: supplier.terms, dueDate: supplier.terms === 'credit' ? dueAfter(supplier, date) : '' }
}

/** What stops a line from being saved: nothing typed is ever dropped silently. */
function lineProblem(line: EditLine) {
  const { paid, boxes } = boxesOf(line)
  if (parseFree(line.free) === null || boxes === null || boxes > 100000) return 'invalid_quantity'
  if (line.medicineId === null && line.name.trim().length < 2) return 'invalid_medicine_name'
  if (paid !== 0 && line.cost.text.trim() && (line.cost.per === 'unit' ? unitCostOf : parseCost)(line.cost.text) === null) return 'invalid_cost'
  if (lineDiscount(grossOf(line), line.discount).invalid) return 'invalid_discount'
  if (line.publicPrice.trim() && parsePrice(line.publicPrice) === null) return 'invalid_price'
  if (line.sale.text.trim() && parseCost(line.sale.text) === null) return 'invalid_price'
  if (line.expiryText?.trim() && !line.expiry) return 'invalid_expiry'
  return null
}

/** A draft invoice: header, lines, save; approval puts the boxes into the stock, once. */
export function InvoiceEditor({
  pharmacyId,
  initial,
  startSupplierId,
  start: preset,
  suppliers,
  onSuppliersChanged,
  rights,
  catalog,
  stockIds,
  prices,
  onSaved,
  onApproved,
}: {
  pharmacyId: string
  /** null: a new invoice. */
  initial: Purchase | null
  startSupplierId: string
  /** A new invoice opened from the stock or the sale: its first line. */
  start: StockInStart
  suppliers: Supplier[]
  onSuppliersChanged: () => Promise<void>
  rights: PurchaseRights
  catalog: CatalogMedicine[]
  stockIds: ReadonlySet<string>
  /** Sale price the pharmacy has now, by medicine. */
  prices: ReadonlyMap<string, number>
  onSaved: (invoiceId: string) => void
  onApproved: () => void
}) {
  const { t } = useI18n()
  const tp = t.purchases
  const navigate = useNavigate()
  const { methods, name: methodLabel } = useMethods(pharmacyId)
  // A worker who may not approve neither reads nor types purchase prices: the server keeps what was there.
  const seesCosts = initial ? initial.sees_costs : rights.sees_money || rights.can_approve

  const [invoiceId] = useState(() => initial?.id ?? crypto.randomUUID())
  const [version, setVersion] = useState(initial?.version ?? 0)
  const [head, setHead] = useState<Head>(() => {
    const start = headOf(initial, startSupplierId)
    return initial ? start : { ...start, ...termsOf(suppliers.find((s) => s.id === startSupplierId), start.date) }
  })
  const [first] = useState<EditLine | null>(() => {
    if (initial) return null
    const known = preset.medicineId ? catalog.find((m) => m.id === preset.medicineId) : undefined
    if (!known && !preset.name) return null
    const line = newLine(known ? { medicineId: known.id, name: known.name, form: known.form, price: prices.get(known.id) } : { medicineId: null, name: preset.name! })
    return { ...line, barcode: preset.barcode ?? '', expiry: preset.expiry ?? '', lot: preset.lot ?? '' }
  })
  const [lines, setLines] = useState<EditLine[]>(() => (initial ? linesOf(initial) : first ? [first] : []))
  const [memory, setMemory] = useState<Record<string, PriceMemory>>({})
  const medicineKey = [...new Set(lines.flatMap((l) => (l.medicineId ? [l.medicineId] : [])))].sort().slice(0, 300).join(',')
  useEffect(() => {
    if (!seesCosts || !medicineKey) return
    let active = true
    // A hint only: without it the invoice is typed as before.
    getPriceMemory(pharmacyId, medicineKey.split(','), head.supplierId || null)
      .then((m) => active && setMemory(m))
      .catch(() => undefined)
    return () => {
      active = false
    }
  }, [pharmacyId, medicineKey, head.supplierId, seesCosts])
  const snapshot = JSON.stringify([head, lines])
  // What was last saved: anything else is a change that would be lost.
  const [saved, setSaved] = useState(snapshot)
  const dirty = useRef(false)
  useLayoutEffect(() => {
    dirty.current = snapshot !== saved
  }, [snapshot, saved])

  const [query, setQuery] = useState('')
  // The cell to put the cursor in after a line was added.
  const [focusCell, setFocusCell] = useState<{ line: string; cell: 'name' | 'quantity' | 'sale' } | null>(first ? { line: first.id, cell: 'quantity' } : null)
  // « Net to pay » as printed on the paper: only compared, never saved.
  const [paperNet, setPaperNet] = useState('')
  const [detailsOpen, setDetailsOpen] = useState(() => !!(initial?.note || initial?.reference || initial?.discount))
  const [pending, setPending] = useState<Pending | null>(null)
  const [scanning, setScanning] = useState(false)
  const [looking, setLooking] = useState(false)
  const [added, setAdded] = useState<string | null>(null)
  const [sheet, setSheet] = useState<'supplier' | 'import' | 'approve' | 'delete' | null>(null)
  const [method, setMethod] = useState('cash')
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<string | null>(null)
  const [message, setMessage] = useState<string | null>(null)
  const [mergedCount, setMergedCount] = useState(0)
  const searchRef = useRef<HTMLInputElement>(null)
  const rules = usePricingRules(pharmacyId)

  // Leaving with lines not saved asks first.
  const blocker = useBlocker(useCallback(() => dirty.current, []))
  useEffect(() => {
    const warn = (e: BeforeUnloadEvent) => {
      if (dirty.current) e.preventDefault()
    }
    window.addEventListener('beforeunload', warn)
    return () => window.removeEventListener('beforeunload', warn)
  }, [])

  useEffect(() => {
    if (!focusCell) return
    const input = document.querySelector<HTMLInputElement>(`[data-line="${focusCell.line}"] [data-cell="${focusCell.cell}"]`)
    input?.focus()
    input?.scrollIntoView({ block: 'center', behavior: 'smooth' })
  }, [focusCell])

  const discount = parseAmount(head.discount) ?? 0
  const totals = useMemo(() => invoiceTotals(lines.map(figuresOf), discount), [lines, discount])

  const focusSearch = () => window.setTimeout(() => searchRef.current?.focus({ preventScroll: false }), 0)

  const start = (line: EditLine, note: string | null = null) => {
    setError(null)
    setMessage(null)
    setAdded(null)
    setQuery('')
    setScanning(false)
    if (lines.length >= MAX_LINES) return setError(tp.tooManyLines)
    // A scanned code nobody could name, with its batch and date, goes to the product chosen next.
    const added = withRule({ ...line, ...pending, note }, rules)
    setLines((all) => [...all, added])
    setAdded(added.name || null)
    setFocusCell({ line: added.id, cell: added.medicineId === null && !added.name ? 'name' : 'quantity' })
    setPending(null)
  }

  const pickMedicine = (m: { id: string; name: string; form: string | null }, extra: Partial<EditLine> = {}, note: string | null = null) =>
    start({ ...newLine({ medicineId: m.id, name: m.name, form: m.form, price: prices.get(m.id) }), ...extra }, note)

  const onCode = async (raw: string, fromCamera: boolean) => {
    if (fromCamera) scanFeedback()
    setScanning(false)
    setError(null)
    setMessage(null)
    setAdded(null)
    setQuery('')
    const info = parseScan(raw)
    if (!isValidBarcode(info.code)) return setError(t.pro.errors.invalid_barcode)
    const box: Pending = { barcode: info.code, expiry: info.expiry ?? '', lot: info.lot ?? '' }
    setPending(null)
    setLooking(true)
    try {
      const found = await identifyBarcode(pharmacyId, info.code)
      if (isResolved(found)) pickMedicine(found.medicine, box)
      else if (found.state === 'suggested') pickMedicine(found.medicine, box, tp.fromSuggestion)
      else if (found.state === 'reference')
        start(
          { ...newLine({ medicineId: null, name: [found.name, found.brand].filter(Boolean).join(' — '), form: found.form }), ...box },
          tp.fromReference.replace('{source}', found.source === 'bdpm' ? t.barcodes.sourceBdpm : 'Open Beauty Facts'),
        )
      else {
        setPending(box)
        focusSearch()
      }
    } catch (e) {
      setPending(box)
      setError(proErrorMessage(e, t))
    } finally {
      setLooking(false)
    }
  }

  const draft = (head: Head, ready: EditLine[], entering: boolean): PurchaseDraft => ({
    id: invoiceId,
    supplier_id: head.supplierId,
    ref: head.ref.trim(),
    date: head.date,
    terms: head.terms,
    due_date: head.terms === 'credit' ? head.dueDate || null : null,
    discount,
    note: head.note,
    reference: head.reference,
    version,
    lines: ready.map((l) => (entering ? withoutCost(toServer(l)) : toServer(l))),
  })

  const cashSupplier = findCashSupplier(suppliers)
  // « شراء نقدي » stands for « not said »: it is shown as no supplier, and never for a debt.
  const saidSupplier = head.supplierId && head.supplierId !== cashSupplier?.id ? head.supplierId : ''

  const atLine = (i: number, error: string) => tp.atLine.replace('{n}', String(i + 1)).replace('{error}', error)

  /** `entering`: the boxes go into the stock now, and the server needs a sale price it has or can work out. */
  const problem = (entering = false): string | null => {
    if (head.terms === 'credit' && !saidSupplier) return tp.creditNeedsSupplier
    for (const [i, line] of lines.entries()) {
      const wrong = lineProblem(line)
      if (wrong) return atLine(i, t.pro.errors[wrong])
      if (entering && !line.sale.text.trim() && line.currentPrice === null && !grossOf(line)) {
        setFocusCell({ line: line.id, cell: 'sale' })
        return atLine(i, t.pro.errors.price_required)
      }
    }
    return null
  }

  const failure = (e: unknown) => {
    const line = Number((e as { details?: string | null }).details)
    const text = proErrorMessage(e, t)
    // The field it is about is folded away: show it.
    const code = (e as { message?: string }).message ?? ''
    if (['duplicate_invoice', 'invalid_date', 'due_date_required', 'invalid_discount'].includes(code)) setDetailsOpen(true)
    setError(Number.isInteger(line) && line > 0 ? tp.atLine.replace('{n}', String(line)).replace('{error}', text) : text)
  }

  /** The new version, or null when nothing was saved (the reason is shown). */
  const save = async (entering = false): Promise<number | null> => {
    const wrong = problem(entering)
    setError(wrong)
    setMessage(null)
    if (wrong) return null
    setBusy(true)
    try {
      // What was left empty is filled in: the cash supplier, an internal number, the due date.
      const filled = { supplierId: head.supplierId, ref: head.ref.trim(), dueDate: head.dueDate }
      if (!filled.supplierId) {
        filled.supplierId = await cashSupplierId(pharmacyId, suppliers, rights.can_manage)
        set({ supplierId: filled.supplierId })
        await onSuppliersChanged().catch(() => undefined)
      }
      if (!filled.ref) {
        filled.ref = await getInternalInvoiceRef(pharmacyId)
        set({ ref: filled.ref })
      }
      if (head.terms === 'credit' && !filled.dueDate) {
        filled.dueDate = dueAfter(chosen, head.date)
        set({ dueDate: filled.dueDate })
      }
      const sent = { ...head, ...filled }
      const { lines: ready, merged } = mergeLines(lines)
      const next = await savePurchaseDraft(pharmacyId, draft(sent, ready, entering))
      setVersion(next)
      if (merged) {
        setLines(ready)
        setMergedCount(merged)
      }
      setSaved(JSON.stringify([sent, ready]))
      dirty.current = false
      return next
    } catch (e) {
      failure(e)
      return null
    } finally {
      setBusy(false)
    }
  }

  const saveOnly = async () => {
    if ((await save()) === null) return
    setMessage(rights.can_approve ? tp.draftSaved : tp.sentToOwner)
    onSaved(invoiceId)
  }

  const approve = async () => {
    const next = await save(true)
    if (next === null) return setSheet(null)
    onSaved(invoiceId)
    setBusy(true)
    try {
      await approvePurchase(pharmacyId, invoiceId, next, method)
      setSheet(null)
      onApproved()
    } catch (e) {
      setSheet(null)
      // The draft goes back to empty purchase prices rather than keeping the zeros sent to be approved.
      if (uncosted > 0) await save()
      failure(e)
    }
    setBusy(false)
  }

  const remove = async () => {
    setBusy(true)
    try {
      if (version > 0) {
        // The photos first: they cannot be reached once the invoice is gone.
        if (rights.can_approve) await removeInvoiceFiles((await getInvoiceFiles(pharmacyId, invoiceId)).map((f) => f.path))
        await deletePurchaseDraft(pharmacyId, invoiceId)
      }
      dirty.current = false
      navigate('/pro/purchases', { replace: true })
    } catch (e) {
      setSheet(null)
      failure(e)
      setBusy(false)
    }
  }

  const set = (patch: Partial<Head>) => setHead((h) => ({ ...h, ...patch }))
  const active = suppliers.filter((s) => (!s.archived || s.id === head.supplierId) && s.id !== cashSupplier?.id)
  const chosen = suppliers.find((s) => s.id === saidSupplier)
  const undatedLines = lines.filter((l) => !l.expiry).length
  const uncosted = seesCosts ? lines.filter((l) => grossOf(l) === null).length : 0
  // The public sees the sale price: say how many change before it is saved.
  const repriced = lines.filter((l) => {
    const sale = figuresOf(l).saleUnit
    return l.currentPrice !== null && sale !== null && sale !== l.currentPrice
  }).length

  return (
    <>
      <section aria-label={tp.header} className={card}>
        <div className="grid items-start gap-3 sm:grid-cols-[minmax(0,1fr)_auto]">
          <div className="flex min-w-0 flex-col gap-1.5">
            <label htmlFor="purchase-supplier" className="text-sm font-medium">
              {tp.supplier}
            </label>
            <div className="flex gap-2">
              <select
                id="purchase-supplier"
                className={selectClass}
                value={saidSupplier}
                onChange={(e) => {
                  const supplier = suppliers.find((s) => s.id === e.target.value)
                  set({ supplierId: e.target.value, ...(version === 0 ? termsOf(supplier, head.date) : {}) })
                }}
              >
                <option value="">{head.terms === 'cash' ? tp.noSupplierCash : tp.chooseSupplier}</option>
                {active.map((s) => (
                  <option key={s.id} value={s.id}>
                    {s.name}
                  </option>
                ))}
              </select>
              <button
                type="button"
                onClick={() => setSheet('supplier')}
                className="inline-flex h-11 shrink-0 items-center gap-1.5 rounded-control border border-edge px-3 text-sm font-bold hover:bg-mist"
              >
                <Plus size={18} aria-hidden="true" />
                {tp.newSupplier}
              </button>
            </div>
          </div>
          <div className="flex flex-col gap-1.5">
            <span className="text-sm font-medium">{tp.terms}</span>
            <ChipRow label={tp.terms} className="min-h-11 items-center">
              {(['cash', 'credit'] as const).map((terms) => (
                <Chip key={terms} selected={head.terms === terms} onClick={() => set({ terms, dueDate: terms === 'credit' && !head.dueDate ? dueAfter(chosen, head.date) : head.dueDate })}>
                  {tp.termsNames[terms]}
                </Chip>
              ))}
            </ChipRow>
          </div>
        </div>
        {head.terms === 'credit' && head.dueDate && (
          <p className="text-sm text-slate">
            {tp.dueDate}: <DateText day={head.dueDate} />
          </p>
        )}
        {chosen?.has_opening && chosen.opening_date && head.date && head.date <= chosen.opening_date && (
          <p role="status" className="flex items-start gap-2 rounded-control bg-warn-soft p-2 text-sm font-semibold">
            <TriangleAlert size={16} aria-hidden="true" className="mt-0.5 shrink-0 text-warn-ink" />
            {tp.inOpening}
          </p>
        )}
      </section>

      {/* Stays at the top while the lines scroll. */}
      <section aria-label={tp.addProduct} className="sticky top-0 z-30 -mx-4 flex flex-col gap-2 bg-mist px-4 py-2 focus-within:z-50 lg:-mx-8 lg:px-8">
        <MedicineSuggestBox
          pharmacyId={pharmacyId}
          items={catalog}
          stockIds={stockIds}
          value={query}
          onChange={setQuery}
          onPick={(m) => pickMedicine(m)}
          placeholder={tp.search}
          prominent
          inputRef={searchRef}
          onSubmitText={(text) => {
            // A scanner types its code then Enter; a name stays a name.
            const lower = text.toLowerCase()
            const code = startsAsCode(text) || (couldBeCode(text) && !catalog.some((m) => m.name.toLowerCase().includes(lower)))
            if (code) void onCode(text, false)
            return code
          }}
          noMatch={
            <button type="button" className="min-h-11 text-start font-bold text-teal-dark" onClick={() => start(newLine({ medicineId: null, name: query.trim() }))}>
              {tp.addNewNamed.replace('{name}', query.trim())}
            </button>
          }
          end={
            <button
              type="button"
              aria-expanded={scanning}
              aria-label={scanning ? t.pro.stock.stopScan : t.pro.stock.scanWithCamera}
              title={scanning ? t.pro.stock.stopScan : t.pro.stock.scanWithCamera}
              onClick={() => {
                unlockFeedback()
                setScanning((s) => !s)
              }}
              className="inline-flex size-11 items-center justify-center rounded-control bg-navy text-white"
            >
              {scanning ? <X size={20} aria-hidden="true" /> : <ScanBarcode size={20} aria-hidden="true" />}
            </button>
          }
        />
        <div className="flex flex-wrap gap-2">
          <button type="button" onClick={() => start(newLine({ medicineId: null, name: query.trim() }))} className="inline-flex min-h-9 items-center gap-1.5 rounded-control border border-edge bg-white px-3 text-sm font-bold">
            <PackagePlus size={16} aria-hidden="true" />
            {tp.newProduct}
          </button>
          <button type="button" onClick={() => setSheet('import')} className="inline-flex min-h-9 items-center gap-1.5 rounded-control border border-edge bg-white px-3 text-sm font-bold">
            <FileSpreadsheet size={16} aria-hidden="true" />
            {tp.importFile}
          </button>
        </div>
        {added && (
          <p role="status" className="flex items-center gap-2 text-sm font-semibold text-teal-dark">
            <CircleCheck size={16} aria-hidden="true" className="shrink-0" />
            <span className="min-w-0 truncate">
              {tp.lineAdded}: <bdi>{added}</bdi>
            </span>
          </p>
        )}
      </section>

      {scanning && (
        <Suspense fallback={<div className="aspect-[4/3] rounded-card bg-navy" />}>
          <BarcodeScanner onScan={(text) => void onCode(text, true)} />
        </Suspense>
      )}
      {looking && <p role="status" className="text-sm text-slate">{t.barcodes.checking}</p>}
      {pending && (
        <p role="status" className="flex items-start gap-2 rounded-card bg-warn-soft p-3 text-sm font-medium">
          <TriangleAlert size={18} aria-hidden="true" className="mt-0.5 shrink-0 text-warn-ink" />
          <span>
            {tp.unknownCode} <bdi dir="ltr">{pending.barcode}</bdi>
          </span>
        </p>
      )}

      <InvoiceLines lines={lines} onChange={setLines} rules={rules} seesCosts={seesCosts} memory={memory} onDone={focusSearch} />

      <section aria-label={tp.summary} className="flex flex-col gap-3 rounded-card bg-navy p-4 text-white">
        <p className="flex flex-wrap justify-between gap-2 font-bold">
          <span>
            <Plural n={lines.length} forms={tp.lines} />
          </span>
          <span>
            <Plural n={totals.boxes} forms={tp.boxes} />
          </span>
        </p>
        {seesCosts && (
          <>
            {discount > 0 && (
              <p className="flex justify-between gap-2 text-on-navy">
                <span>{tp.beforeDiscount}</span>
                <Money value={totals.subtotal} />
              </p>
            )}
            <p className="flex justify-between gap-2 font-display text-2xl font-extrabold">
              <span>{tp.total}</span>
              <Money value={totals.total} />
            </p>
          </>
        )}
      </section>

      <button
        type="button"
        aria-expanded={detailsOpen}
        onClick={() => setDetailsOpen((o) => !o)}
        className="inline-flex min-h-11 items-center gap-1.5 self-start rounded-control px-2 text-sm font-bold text-teal-dark hover:bg-mist"
      >
        <ChevronDown size={18} aria-hidden="true" className={detailsOpen ? 'rotate-180' : ''} />
        {tp.details}
      </button>
      {detailsOpen && (
        <>
          <section aria-label={tp.details} className={card}>
            <div className="grid items-start gap-3 sm:grid-cols-2 xl:grid-cols-3">
              <TextField label={tp.ref} dir="ltr" autoComplete="off" maxLength={60} value={head.ref} onChange={(e) => set({ ref: e.target.value })} hint={tp.refAuto} />
              <TextField label={tp.date} type="date" dir="ltr" max={nouakchottToday()} value={head.date} onChange={(e) => set({ date: e.target.value })} />
              {head.terms === 'credit' && (
                <TextField label={tp.dueDate} type="date" dir="ltr" min={head.date} value={head.dueDate} onChange={(e) => set({ dueDate: e.target.value })} />
              )}
              <TextField label={tp.reference2} dir="ltr" autoComplete="off" maxLength={60} value={head.reference} onChange={(e) => set({ reference: e.target.value })} />
              {seesCosts && (
                <TextField
                  label={`${tp.discount} (${t.units.currency})`}
                  inputMode="decimal"
                  dir="ltr"
                  autoComplete="off"
                  value={head.discount}
                  onChange={(e) => set({ discount: amountDraft(e.target.value) })}
                  hint={<AmountEcho text={head.discount} />}
                />
              )}
              <TextField label={tp.note} dir="auto" maxLength={300} value={head.note} onChange={(e) => set({ note: e.target.value })} />
              {seesCosts && (
                <TextField
                  label={`${tp.paperNet} (${t.units.currency})`}
                  inputMode="decimal"
                  dir="ltr"
                  autoComplete="off"
                  value={paperNet}
                  onChange={(e) => setPaperNet(amountDraft(e.target.value))}
                  hint={<AmountEcho text={paperNet} />}
                />
              )}
            </div>
            {seesCosts && <PaperCheck total={totals.total} paper={paperNet} />}
            {chosen && (chosen.customer_no || chosen.rep_name) && (
              <p className="flex flex-wrap gap-x-3 text-sm text-slate">
                {chosen.customer_no && (
                  <span>
                    {tp.customerNo}: <bdi dir="ltr">{chosen.customer_no}</bdi>
                  </span>
                )}
                {chosen.rep_name && (
                  <span>
                    {tp.repName}: <bdi>{chosen.rep_name}</bdi>
                  </span>
                )}
              </p>
            )}
            {initial && (
              <p className="text-sm text-slate">
                {tp.enteredOn}: <DateText day={initial.created_at.slice(0, 10)} />
                {initial.created_by && (
                  <>
                    {' · '}
                    {tp.createdBy}: <bdi>{initial.created_by}</bdi>
                  </>
                )}
              </p>
            )}
          </section>

          {rights.can_approve && (
            <InvoicePhotos
              pharmacyId={pharmacyId}
              invoiceId={invoiceId}
              exists={version > 0}
              canAdd={rights.can_write}
              canRemove={rights.can_write}
              ensureSaved={async () => {
                if (version > 0 && !dirty.current) return true
                if ((await save()) === null) return false
                onSaved(invoiceId)
                return true
              }}
            />
          )}
        </>
      )}

      {mergedCount > 0 && (
        <p role="status" className="rounded-card bg-teal-soft p-3 text-sm font-semibold">
          <Plural n={mergedCount} forms={tp.mergedLines} />
        </p>
      )}
      {error && <Alert kind="error">{error}</Alert>}
      {message && <Alert kind="success">{message}</Alert>}

      <div className="mb-4 flex flex-wrap gap-2">
        {rights.can_approve ? (
          <>
            <Button
              type="button"
              disabled={busy || lines.length === 0}
              onClick={() => {
                const wrong = problem(true)
                setError(wrong)
                if (!wrong) setSheet('approve')
              }}
            >
              <BadgeCheck size={18} aria-hidden="true" />
              {tp.enter}
            </Button>
            <Button type="button" variant="secondary" loading={busy && sheet === null} disabled={busy} onClick={() => void saveOnly()}>
              <Save size={18} aria-hidden="true" />
              {tp.saveDraft}
            </Button>
          </>
        ) : (
          <Button type="button" loading={busy && sheet === null} disabled={busy || lines.length === 0} onClick={() => void saveOnly()}>
            <Send size={18} aria-hidden="true" />
            {tp.sendToOwner}
          </Button>
        )}
        {version > 0 && (
          <Button type="button" variant="secondary" disabled={busy} onClick={() => setSheet('delete')}>
            <Trash2 size={18} aria-hidden="true" />
            {tp.deleteDraft}
          </Button>
        )}
      </div>
      {!rights.can_approve && <p className="mb-4 text-sm text-slate">{tp.awaitsApproval}</p>}

      <BottomSheet open={sheet === 'supplier'} onClose={() => setSheet(null)} title={tp.newSupplier}>
        {sheet === 'supplier' && (
          <AddSupplier
            pharmacyId={pharmacyId}
            canSetOpening={rights.can_manage}
            onFromDirectory={async (id) => {
              await onSuppliersChanged()
              set({ supplierId: id })
              setSheet(null)
            }}
            onCreated={async (id) => {
              await onSuppliersChanged()
              set({ supplierId: id })
              setSheet(null)
            }}
          />
        )}
      </BottomSheet>
      <BottomSheet open={sheet === 'import'} onClose={() => setSheet(null)} title={tp.importFile}>
        {sheet === 'import' && (
          <ImportLines
            pharmacyId={pharmacyId}
            supplierId={head.supplierId}
            room={MAX_LINES - lines.length}
            seesCosts={seesCosts}
            onAdd={(more) => {
              const { lines: ready, merged } = mergeLines([...lines, ...more])
              setLines(ready.map((l) => withRule(l, rules)))
              setMergedCount(merged)
              setSheet(null)
              focusSearch()
            }}
          />
        )}
      </BottomSheet>
      <BottomSheet open={sheet === 'approve'} onClose={() => setSheet(null)} title={tp.enter}>
        {sheet === 'approve' && (
          <Form
            onSubmit={(e) => {
              e.preventDefault()
              void approve()
            }}
            className="flex flex-col gap-3"
          >
            <p>{tp.approveText}</p>
            <p className="flex flex-wrap justify-between gap-2">
              <span className="font-bold">
                <bdi>{chosen?.name ?? tp.noSupplierCash}</bdi>
              </span>
              <span className="font-bold">{tp.termsNames[head.terms]}</span>
            </p>
            {undatedLines > 0 && (
              <p role="status" className="flex items-start gap-2 rounded-control bg-warn-soft p-2 text-sm font-semibold">
                <TriangleAlert size={16} aria-hidden="true" className="mt-0.5 shrink-0 text-warn-ink" />
                <Plural n={undatedLines} forms={tp.undatedLines} />
              </p>
            )}
            {uncosted > 0 && (
              <p role="status" className="flex items-start gap-2 rounded-control bg-warn-soft p-2 text-sm font-semibold">
                <TriangleAlert size={16} aria-hidden="true" className="mt-0.5 shrink-0 text-warn-ink" />
                <Plural n={uncosted} forms={tp.uncostedLines} />
              </p>
            )}
            {repriced > 0 && (
              <p role="status" className="flex items-start gap-2 rounded-control bg-warn-soft p-2 text-sm font-semibold">
                <TriangleAlert size={16} aria-hidden="true" className="mt-0.5 shrink-0 text-warn-ink" />
                <Plural n={repriced} forms={tp.repricedLines} />
              </p>
            )}
            {seesCosts && <PaperCheck total={totals.total} paper={paperNet} />}
            <p className="flex justify-between gap-2 font-display text-xl font-extrabold">
              <span>{tp.total}</span>
              <Money value={totals.total} />
            </p>
            {head.terms === 'cash' ? (
              <MethodChoice methods={methods} name={methodLabel} value={method} onChange={setMethod} />
            ) : (
              <p className="font-semibold">
                {tp.dueDate}: <DateText day={head.dueDate || dueAfter(chosen, head.date)} />
              </p>
            )}
            <Button type="submit" loading={busy}>
              <BadgeCheck size={18} aria-hidden="true" />
              {tp.enter}
            </Button>
          </Form>
        )}
      </BottomSheet>
      <BottomSheet open={sheet === 'delete'} onClose={() => setSheet(null)} title={tp.deleteDraft}>
        <div className="flex flex-col gap-3">
          <p>{tp.deleteDraftText}</p>
          <Button type="button" variant="danger" loading={busy} onClick={() => void remove()}>
            {tp.deleteDraft}
          </Button>
        </div>
      </BottomSheet>
      <BottomSheet open={blocker.state === 'blocked'} onClose={() => blocker.reset?.()} title={tp.unsavedTitle}>
        <div className="flex flex-col gap-3">
          <p>{tp.unsavedText}</p>
          <Button type="button" onClick={() => blocker.reset?.()}>
            {tp.stay}
          </Button>
          <Button type="button" variant="secondary" onClick={() => blocker.proceed?.()}>
            {tp.leave}
          </Button>
        </div>
      </BottomSheet>
    </>
  )
}

/** Does what was typed add up to what the paper says? A word and an icon, not the colour alone. */
function PaperCheck({ total, paper }: { total: number; paper: string }) {
  const { t } = useI18n()
  const tp = t.purchases
  const value = parseAmount(paper)
  if (value === null) return null
  const difference = Math.round((total - value) * 100) / 100
  return difference === 0 ? (
    <p role="status" className="flex items-center gap-2 rounded-control bg-teal-soft p-2 font-bold text-navy">
      <CircleCheck size={18} aria-hidden="true" className="shrink-0" />
      {tp.paperMatch}
    </p>
  ) : (
    <p role="status" className="flex items-start gap-2 rounded-control bg-warn-soft p-2 font-bold text-warn-ink">
      <TriangleAlert size={18} aria-hidden="true" className="mt-0.5 shrink-0" />
      <span>
        {difference > 0 ? tp.paperAbove : tp.paperBelow} <Money value={Math.abs(difference)} />
      </span>
    </p>
  )
}
