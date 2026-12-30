import { CircleCheck, CircleX, CloudOff, LoaderCircle, PackagePlus, Pill, Printer, ScanBarcode, Search, TriangleAlert, X } from 'lucide-react'
import { useCallback, useEffect, useMemo, useRef, useState, type FormEvent, type RefObject } from 'react'
import { Alert, Button, Form, TextField } from '../../components/Form'
import { Ago, Ltr, Num, Price } from '../../components/Numbers'
import { Plural, Template } from '../../components/Template'
import { BottomSheet } from '../../components/ui/BottomSheet'
import {
  addStockBatch,
  getMedicineByBarcode,
  getSellData,
  isManagerRole,
  isResolved,
  identifyBarcode,
  sellOrQueue,
  type CartPayment,
  type CatalogMedicine,
  type DisputedBarcode,
  type ReferenceBarcode,
  type SellData,
  type SellItem,
  type SuggestedBarcode,
  type UnknownBarcode,
} from '../../data'
import { useI18n } from '../../i18n/context'
import { expiryProblem } from '../../lib/expiry'
import { isNativeApp } from '../../lib/native'
import { BarcodeResolve } from '../../pro/BarcodeResolve'
import { CartView } from '../../pro/cart/CartView'
import { PaymentStep } from '../../pro/cart/PaymentStep'
import { PendingSales } from '../../pro/cart/PendingSales'
import { totals, useCart } from '../../pro/cart/useCart'
import { proErrorMessage } from '../../pro/errors'
import { ExpiryField } from '../../pro/ExpiryField'
import { InvoiceSheet } from '../../pro/invoice/InvoiceSheet'
import { MedicineSuggestBox } from '../../pro/MedicineSuggestBox'
import { useMembership, type Membership } from '../../pro/membership'
import { costOk, parseCost, parsePrice } from '../../pro/price'
import { PriceTrio } from '../../pro/PriceTrio'
import { stockInPath } from '../../pro/purchases/stockIn'
import { StockInLink } from '../../pro/purchases/StockInLink'
import { ProPage } from '../../pro/ProPage'
import { SellTabs } from '../../pro/HubTabs'
import { SellLogButton } from '../../pro/SellLogButton'
import { SaleLocationNotice } from '../../pro/SaleLocationNotice'
import { useSaleLocation } from '../../pro/useSaleLocation'
import { BarcodeScanner } from '../../sell/BarcodeScanner'
import { isValidBarcode, normalizeBarcode, scanFeedback, unlockFeedback, couldBeCode, startsAsCode } from '../../sell/scan'

type Medicine = CatalogMedicine
/** A code that is not in this pharmacy's list: what the dictionary says about it. */
type Unknown = { code: string; medicine: Medicine | null; resolution: SuggestedBarcode | DisputedBarcode | ReferenceBarcode | UnknownBarcode | null }

const asMedicine = (i: SellItem): Medicine => ({ id: i.medicine_id, name: i.name, dci: i.dci, form: i.form, barcode: null })

function MedicineTitle({ m }: { m: Medicine }) {
  return (
    <div className="flex items-start gap-2">
      <Pill size={20} aria-hidden="true" className="mt-0.5 shrink-0 text-navy" />
      <div className="flex min-w-0 flex-col items-start">
        <bdi dir="ltr" className="max-w-full font-semibold">
          {m.name}
          {m.form && <span className="font-normal text-slate"> · {m.form}</span>}
        </bdi>
        {(m.dci || m.holder) && (
          <bdi dir="ltr" className="max-w-full text-sm text-slate">
            {[m.dci, m.holder].filter(Boolean).join(' · ')}
          </bdi>
        )}
      </div>
    </div>
  )
}

/** Medicine known but not in this pharmacy's stock list: the owner can add it. */
function NotStocked({ pharmacyId, medicine, isOwner, onAdded }: { pharmacyId: string; medicine: Medicine; isOwner: boolean; onAdded: () => void }) {
  const { t } = useI18n()
  const [quantity, setQuantity] = useState('')
  const [expiresOn, setExpiresOn] = useState('')
  const [price, setPrice] = useState('')
  const [cost, setCost] = useState('')
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<string | null>(null)

  const submit = async (event: FormEvent) => {
    event.preventDefault()
    const p = parsePrice(price)
    if (p === null || Number(quantity) < 1 || expiryProblem(expiresOn) !== null || !costOk(cost)) return
    setBusy(true)
    setError(null)
    try {
      await addStockBatch(pharmacyId, medicine.id, { quantity: Number(quantity), expiresOn, price: p, ...(parseCost(cost) ? { cost: parseCost(cost)! } : {}) })
      setBusy(false)
      onAdded()
    } catch (error) {
      setBusy(false)
      setError(proErrorMessage(error, t))
    }
  }

  return (
    <div className="flex flex-col gap-3">
      <p className="text-sm">{t.sell.notStocked}</p>
      {isOwner ? (
        <Form onSubmit={submit} className="flex flex-col gap-3">
          <StockInLink to={stockInPath({ medicineId: medicine.id })} />
          <h3 className="font-semibold">{t.pro.stock.onShelfTitle}</h3>
          <TextField
            label={t.pro.stock.quantity}
            inputMode="numeric"
            dir="ltr"
            required
            value={quantity}
            onChange={(e) => setQuantity(e.target.value.replace(/\D/g, '').slice(0, 6))}
          />
          <ExpiryField value={expiresOn} onChange={setExpiresOn} />
          <PriceTrio sale={price} onSale={setPrice} cost={cost} onCost={setCost} official={medicine.official_price} />
          <div>
            <Button
              type="submit"
              loading={busy}
              loadingLabel={t.pro.adding}
              disabled={Number(quantity) < 1 || parsePrice(price) === null || expiryProblem(expiresOn) !== null || !costOk(cost)}
            >
              <PackagePlus size={18} aria-hidden="true" />
              {t.pro.stock.addToStock}
            </Button>
          </div>
        </Form>
      ) : (
        <p className="text-sm text-slate">{t.sell.askOwnerStock}</p>
      )}
      {error && <Alert kind="error">{error}</Alert>}
    </div>
  )
}

/** Text that is a barcode (typed, or sent by a hand scanner) rather than a medicine name. */

/** Focus without moving the page: the box is already on screen (sticky). */
const focusBox = (ref: RefObject<HTMLInputElement | null>) => ref.current?.focus({ preventScroll: true })

/**
 * The one box of the sale: a name (this pharmacy's stock; a pick puts one box in the cart) or a barcode
 * (Enter), with the camera button inside.
 */
function AddBox({
  pharmacyId,
  items,
  inputRef,
  query,
  onQuery,
  onPick,
  onCode,
  scanning,
  onToggleScan,
}: {
  pharmacyId: string
  items: SellItem[]
  inputRef: RefObject<HTMLInputElement | null>
  query: string
  onQuery: (text: string) => void
  onPick: (item: SellItem) => void
  onCode: (code: string) => void
  scanning: boolean
  onToggleScan: () => void
}) {
  const { t } = useI18n()
  const medicines = useMemo(() => items.map(asMedicine), [items])
  const byId = useMemo(() => new Map(items.map((i) => [i.medicine_id, i])), [items])
  const stockIds = useMemo(() => new Set(byId.keys()), [byId])
  // Ready for typing when the page opens, and again after the payment step.
  useEffect(() => {
    focusBox(inputRef)
  }, [inputRef])
  const text = query.trim()
  return (
    <MedicineSuggestBox
      pharmacyId={pharmacyId}
      items={medicines}
      stockIds={stockIds}
      value={query}
      onChange={onQuery}
      onPick={(m) => {
        const item = byId.get(m.id)
        if (!item || item.quantity <= 0) return
        onPick(item)
      }}
      placeholder={t.cart.searchPlaceholder}
      prominent
      inputRef={inputRef}
      onSubmitText={(value) => {
        // A name that matches nothing but looks like a code (letters and digits) is looked up as one.
        const code = startsAsCode(value) || (couldBeCode(value) && !medicines.some((m) => m.name.toLowerCase().includes(value.toLowerCase())))
        if (code) onCode(value)
        return code
      }}
      noMatch={
        startsAsCode(text) || couldBeCode(text) ? (
          <button type="button" className="flex min-h-11 w-full items-center gap-2 font-semibold text-teal-dark" onClick={() => onCode(text)}>
            <Search size={18} aria-hidden="true" />
            {t.cart.lookupCode} <Ltr>{text}</Ltr>
          </button>
        ) : items.length === 0 ? (
          t.sell.nameSearchEmptyStock
        ) : (
          t.sell.nameSearchNoMatch
        )
      }
      end={
        <button
          type="button"
          aria-pressed={scanning}
          aria-label={scanning ? t.pro.stock.stopScan : t.pro.stock.scanWithCamera}
          title={scanning ? t.pro.stock.stopScan : t.pro.stock.scanWithCamera}
          onClick={onToggleScan}
          className="flex size-11 items-center justify-center rounded-control bg-navy text-white hover:bg-navy/90 focus-visible:outline-2 focus-visible:outline-offset-1 focus-visible:outline-teal"
        >
          {scanning ? <X size={20} aria-hidden="true" /> : <ScanBarcode size={20} aria-hidden="true" />}
        </button>
      }
      renderEnd={(m) => {
        const item = byId.get(m.id)
        const quantity = item?.quantity ?? 0
        return (
          <span className={`inline-flex items-center gap-2 text-sm tabular-nums ${quantity <= 0 ? 'text-danger' : 'text-slate'}`}>
            {item?.sale_price != null && (
              <span className="font-bold text-navy">
                <Price value={item.sale_price} />
              </span>
            )}
            {quantity <= 0 ? (
              <span className="inline-flex items-center gap-1">
                <CircleX size={14} aria-hidden="true" />
                {t.pro.stock.out}
              </span>
            ) : (
              <Plural n={quantity} forms={t.sell.boxCount} />
            )}
          </span>
        )
      }}
    />
  )
}

/** ticketId: null while the sale waits on the phone (no invoice before the server has it). */
type Done = { ticketId: string | null; queued: boolean; total: number; change: number }

function Seller({ membership }: { membership: Membership }) {
  const { t } = useI18n()
  const tc = t.cart
  const pharmacyId = membership.pharmacy_id
  const manager = isManagerRole(membership.role)
  const [data, setData] = useState<SellData | null>(null)
  const [loadError, setLoadError] = useState<string | null>(null)
  const [version, setVersion] = useState(0)
  const [scanning, setScanning] = useState(false)
  const [query, setQuery] = useState('')
  const searchRef = useRef<HTMLInputElement>(null)
  const scannerRef = useRef<HTMLDivElement>(null)
  const unknownRef = useRef<HTMLElement>(null)
  const [added, setAdded] = useState<string | null>(null)
  const [unknown, setUnknown] = useState<Unknown | null>(null)
  const [looking, setLooking] = useState(false)
  const [error, setError] = useState<string | null>(null)
  const [paying, setPaying] = useState(false)
  const [busy, setBusy] = useState(false)
  const [done, setDone] = useState<Done | null>(null)
  // 071: the sale whose invoice was asked for. Apart from « done », which the next scan clears.
  const [invoicing, setInvoicing] = useState<string | null>(null)
  const cart = useCart(pharmacyId)
  // 059: the position is read when the page opens, and checked again at each confirmation.
  const where = useSaleLocation(pharmacyId, data?.location)

  const reload = useCallback(() => setVersion((v) => v + 1), [])
  useEffect(() => {
    let active = true
    getSellData(pharmacyId).then(
      (next) => {
        if (!active) return
        setData(next)
        setLoadError(null)
      },
      (e: unknown) => active && setLoadError(proErrorMessage(e, t)),
    )
    return () => {
      active = false
    }
  }, [pharmacyId, version, t])
  useEffect(() => {
    window.addEventListener('online', reload)
    return () => window.removeEventListener('online', reload)
  }, [reload])

  const items = useMemo(() => new Map((data?.items ?? []).map((i) => [i.medicine_id, i])), [data])
  const byCode = useMemo(() => {
    const map = new Map<string, SellItem>()
    for (const i of data?.items ?? []) for (const code of i.barcodes) map.set(normalizeBarcode(code), i)
    return map
  }, [data])
  const sum = totals(cart.cart, items)

  const put = (item: SellItem) => {
    setUnknown(null)
    setError(null)
    setDone(null)
    if (item.quantity <= 0) {
      setAdded(null)
      setError(t.sell.outOfStock)
      return
    }
    cart.add(item.medicine_id)
    setAdded(item.name)
    setQuery('')
    focusBox(searchRef)
  }

  const open = async (raw: string, fromCamera: boolean) => {
    const code = normalizeBarcode(raw)
    if (fromCamera) scanFeedback()
    setScanning(false)
    setAdded(null)
    setUnknown(null)
    setError(null)
    setDone(null)
    setQuery('')
    if (!isValidBarcode(code)) return setError(t.pro.errors.invalid_barcode)
    const known = byCode.get(code)
    if (known) return put(known)
    if (data?.offline) return setError(tc.unknownOffline)
    setLooking(true)
    try {
      // The shared dictionary (045): a known code of a stocked medicine goes to the cart.
      const resolution = await identifyBarcode(pharmacyId, code)
      if (!isResolved(resolution)) return setUnknown({ code, medicine: null, resolution })
      const medicine = await getMedicineByBarcode(pharmacyId, code)
      const item = medicine && items.get(medicine.id)
      if (item) put(item)
      else setUnknown({ code, medicine, resolution: null })
    } catch (e) {
      setError(proErrorMessage(e, t))
    } finally {
      setLooking(false)
    }
  }

  const sell = async (payments: CartPayment[], cashReceived: number | null) => {
    setBusy(true)
    setError(null)
    const checked = await where.check()
    if (!checked.ok) return setBusy(false)
    const sale = {
      key: cart.cart.key,
      pharmacyId,
      items: sum.lines.map((l) => ({
        medicine_id: l.medicine_id,
        quantity: l.quantity,
        ...(l.unit !== null && l.unit !== l.list ? { unit_price: l.unit } : {}),
      })),
      // No discount on the whole ticket: a price is changed on its line (074).
      discount: 0,
      payments,
      cashReceived,
      location: checked.location,
      device: checked.device,
    }
    try {
      const sent = await sellOrQueue(sale, { total: sum.total, lines: sum.lines.map((l) => ({ name: l.item.name, quantity: l.quantity })) })
      const cash = payments.find((p) => p.method === 'cash')?.amount ?? 0
      setDone({ ticketId: sent.queued ? null : sent.result.ticket_id, queued: sent.queued, total: sum.total, change: cashReceived === null ? 0 : Math.round((cashReceived - cash) * 100) / 100 })
      cart.clear()
      setPaying(false)
      setAdded(null)
      reload()
    } catch (e) {
      // A refusal about one medicine names it.
      const id = (e as { details?: string | null }).details
      const name = id ? items.get(id)?.name : undefined
      if (!where.refused(e)) setError(name ? `${name}: ${proErrorMessage(e, t)}` : proErrorMessage(e, t))
      reload()
    } finally {
      setBusy(false)
    }
  }

  const toggleScan = () => {
    unlockFeedback()
    setUnknown(null)
    setAdded(null)
    setError(null)
    setDone(null)
    setScanning((open) => !open)
  }

  const openPayment = () => {
    setError(null)
    setScanning(false)
    setPaying(true)
    window.scrollTo(0, 0)
  }

  // Computer: « / » or F2 goes to the search box, F9 to the payment.
  const canPay = data !== null && !paying && !busy && sum.problem === null
  useEffect(() => {
    const onKey = (e: KeyboardEvent) => {
      if (e.repeat || e.ctrlKey || e.metaKey || e.altKey) return
      // A « / » typed in a field is part of the text (« 500/30 »).
      const typing = e.target instanceof HTMLElement && e.target.closest('input, textarea, select, [contenteditable]') !== null
      if (e.key === 'F2' || (e.key === '/' && !typing)) {
        e.preventDefault()
        if (busy) return
        setPaying(false)
        searchRef.current?.focus()
      } else if (e.key === 'F9') {
        e.preventDefault()
        if (canPay) openPayment()
      }
    }
    window.addEventListener('keydown', onKey)
    return () => window.removeEventListener('keydown', onKey)
  })

  // What asks for an answer is brought into view, and the phone keyboard gets out of its way.
  useEffect(() => {
    const target = unknown ? unknownRef.current : scanning ? scannerRef.current : null
    if (!target) return
    searchRef.current?.blur()
    target.scrollIntoView({ block: 'center', behavior: 'smooth' })
  }, [unknown, scanning])

  if (!data) {
    return loadError ? (
      <Alert kind="error">{loadError}</Alert>
    ) : (
      <p className="inline-flex items-center gap-2 text-slate">
        <LoaderCircle size={18} aria-hidden="true" className="motion-safe:animate-spin" />
        {t.common.loading}
      </p>
    )
  }

  // A sale on credit names a customer of the server's list: not without a connection.
  const methods = data.settings.methods.filter((m) => m.enabled && !(m.code === 'credit' && data.offline))

  return (
    <>
      {data.offline && (
        <p role="status" className="flex items-start gap-2 rounded-card bg-warn-soft p-3 text-sm font-medium">
          <CloudOff size={18} aria-hidden="true" className="mt-0.5 shrink-0 text-warn-ink" />
          <span>
            {tc.offline} <Template text={tc.savedAt} values={{ ago: <Ago at={data.savedAt} /> }} />
          </span>
        </p>
      )}
      <PendingSales pharmacyId={pharmacyId} onSent={reload} />
      <SaleLocationNotice rule={data.location} state={where} />

      {done && (
        <section role="status" className="flex flex-col items-start gap-1 rounded-card border border-teal bg-teal-soft p-4">
          <p className="inline-flex items-center gap-2 font-bold">
            <CircleCheck size={20} aria-hidden="true" />
            {done.queued ? tc.queuedTitle : tc.doneTitle}
          </p>
          <p className="font-display text-3xl font-extrabold">
            <Price value={done.total} />
          </p>
          {done.change > 0 && (
            <p className="text-lg">
              {tc.change}:{' '}
              <span className="font-extrabold">
                <Price value={done.change} />
              </span>
            </p>
          )}
          {done.queued && <p className="text-sm">{tc.queuedText}</p>}
          {/* The Android app has no print window: a number would be taken with nothing printed. */}
          {done.ticketId && !isNativeApp && (
            <Button type="button" variant="secondary" className="mt-2" onClick={() => setInvoicing(done.ticketId)}>
              <Printer size={18} aria-hidden="true" />
              {t.invoice.printNow}
            </Button>
          )}
        </section>
      )}
      <BottomSheet open={invoicing !== null} onClose={() => setInvoicing(null)} title={t.invoice.title} wide>
        {invoicing && <InvoiceSheet key={invoicing} pharmacyId={pharmacyId} ticketId={invoicing} canIssue canEditHeader={manager} printNow />}
      </BottomSheet>

      {paying && sum.problem === null ? (
        <PaymentStep pharmacyId={pharmacyId} total={sum.total} methods={methods} busy={busy} error={error} onBack={() => setPaying(false)} onConfirm={(p, c) => void sell(p, c)} />
      ) : (
        <>
          {/* Stays at the top while the cart scrolls; above the bottom bar only while its list is open. */}
          <section aria-label={tc.add} className="sticky top-0 z-30 -mx-4 flex flex-col gap-2 bg-mist px-4 py-2 focus-within:z-50 lg:-mx-8 lg:px-8">
            <AddBox
              pharmacyId={pharmacyId}
              items={data.items}
              inputRef={searchRef}
              query={query}
              onQuery={setQuery}
              onPick={put}
              onCode={(code) => void open(code, false)}
              scanning={scanning}
              onToggleScan={toggleScan}
            />
            {added && (
              <p role="status" className="flex items-center gap-2 text-sm font-semibold text-teal-dark">
                <CircleCheck size={16} aria-hidden="true" className="shrink-0" />
                <span className="min-w-0 truncate">
                  <Template text={tc.added} values={{ name: <bdi dir="ltr">{added}</bdi> }} />
                </span>
              </p>
            )}
            {error && <Alert kind="error">{error}</Alert>}
            <p className="hidden text-xs text-slate lg:block">{tc.shortcuts}</p>
          </section>

          {scanning && (
            <div ref={scannerRef}>
              <BarcodeScanner onScan={(text) => void open(text, true)} />
            </div>
          )}

          {looking && (
            <p className="inline-flex items-center gap-2 text-slate">
              <LoaderCircle size={18} aria-hidden="true" className="motion-safe:animate-spin" />
              {t.common.loading}
            </p>
          )}
          {unknown && (
            <section ref={unknownRef} className="flex flex-col gap-3 rounded-card border border-edge bg-white p-4">
              <p className="text-xs text-slate">
                {t.sell.code} <Ltr className="font-medium text-navy">{unknown.code}</Ltr>
              </p>
              {unknown.medicine ? (
                <>
                  <MedicineTitle m={unknown.medicine} />
                  <NotStocked
                    pharmacyId={pharmacyId}
                    medicine={unknown.medicine}
                    isOwner={manager}
                    onAdded={() => {
                      setUnknown(null)
                      reload()
                      focusBox(searchRef)
                    }}
                  />
                </>
              ) : (
                <>
                  <p className="inline-flex items-center gap-2 font-semibold">
                    <TriangleAlert size={18} aria-hidden="true" className="text-warn-ink" />
                    {t.sell.unknown}
                  </p>
                  {unknown.resolution && (
                    <BarcodeResolve
                      key={unknown.resolution.code}
                      pharmacyId={pharmacyId}
                      resolution={unknown.resolution}
                      onResolved={() => void open(unknown.code, false)}
                    />
                  )}
                  <Button
                    variant="secondary"
                    onClick={() => {
                      setUnknown(null)
                      focusBox(searchRef)
                    }}
                    className="w-full"
                  >
                    <Search size={18} aria-hidden="true" />
                    {t.sell.searchByNameAndSell}
                  </Button>
                </>
              )}
            </section>
          )}

          {sum.lines.length === 0 ? (
            !done && <p className="rounded-card bg-white p-4 text-slate">{tc.empty}</p>
          ) : (
            <>
              <CartView sum={sum} actions={cart} costs={data.costs} />
              <Button
                className="h-16 w-full text-xl"
                loading={busy}
                loadingLabel={tc.selling}
                disabled={sum.problem !== null}
                onClick={() => void sell([{ method: 'cash', amount: sum.total }], null)}
              >
                {tc.quickCash} · <Price value={sum.total} />
              </Button>
              <Button variant="secondary" className="h-12 w-full" disabled={sum.problem !== null || busy} onClick={openPayment}>
                {tc.pay}
              </Button>
              <Button variant="secondary" className="self-center" disabled={busy} onClick={() => window.confirm(tc.clearConfirm) && cart.clear()}>
                {tc.clear} (<Num value={sum.lines.length} />)
              </Button>

              {/* Phone: the total and the payment stay in reach, above the bottom bar. */}
              <div aria-hidden="true" className="h-16 lg:hidden" />
              <div className="fixed inset-x-3 bottom-[calc(122px+env(safe-area-inset-bottom))] z-40 mx-auto flex max-w-[454px] items-center gap-3 rounded-[20px] border border-edge bg-white p-2 ps-4 shadow-float lg:hidden">
                <div className="min-w-0 flex-1 leading-tight">
                  <p className="text-xs text-slate">
                    <Plural n={sum.lines.length} forms={tc.itemCount} />
                  </p>
                  <p className="text-xl font-extrabold">
                    <Price value={sum.total} />
                  </p>
                </div>
                <Button className="h-12 min-w-32" loading={busy} loadingLabel={tc.selling} disabled={sum.problem !== null} onClick={openPayment}>
                  {tc.payTitle}
                </Button>
              </div>
            </>
          )}
        </>
      )}
    </>
  )
}

/** Sale of several medicines at once, by barcode or by name, for every writing member. Code-split (loads the scanner). */
export default function SellPage() {
  const { t } = useI18n()
  const { membership, loading } = useMembership()
  const member = membership?.status === 'active' && membership.role !== 'viewer'
  return (
    <ProPage title={t.proNav.sell} subtitle={member ? <bdi>{membership.pharmacy.name}</bdi> : undefined} icon={ScanBarcode} width="narrow" actions={member ? <SellLogButton /> : undefined}>
      {member && <SellTabs />}
      {loading ? (
        <p className="text-slate">{t.common.loading}</p>
      ) : !membership || membership.status !== 'active' || membership.role === 'viewer' ? (
        <p>{t.presence.notMember}</p>
      ) : (
        <Seller key={membership.pharmacy_id} membership={membership} />
      )}
    </ProPage>
  )
}
