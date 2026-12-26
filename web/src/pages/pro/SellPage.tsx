import { CircleCheck, CircleX, CloudOff, LoaderCircle, PackagePlus, Pill, Plus, ScanBarcode, Search, TriangleAlert } from 'lucide-react'
import { useCallback, useEffect, useMemo, useState, type FormEvent } from 'react'
import { Alert, Button, Form, TextField } from '../../components/Form'
import { Ago, Ltr, Num, Price } from '../../components/Numbers'
import { Plural, Template } from '../../components/Template'
import {
  addStockBatch,
  getMedicineByBarcode,
  getSellData,
  isManagerRole,
  isResolved,
  resolveBarcode,
  sellOrQueue,
  type CartPayment,
  type CatalogMedicine,
  type DisputedBarcode,
  type SellData,
  type SellItem,
  type SuggestedBarcode,
  type UnknownBarcode,
} from '../../data'
import { useI18n } from '../../i18n/context'
import { expiryProblem } from '../../lib/expiry'
import { BarcodeResolve } from '../../pro/BarcodeResolve'
import { CartView } from '../../pro/cart/CartView'
import { PaymentStep } from '../../pro/cart/PaymentStep'
import { PendingSales } from '../../pro/cart/PendingSales'
import { totals, useCart } from '../../pro/cart/useCart'
import { proErrorMessage } from '../../pro/errors'
import { ExpiryField } from '../../pro/ExpiryField'
import { MedicineSuggestBox } from '../../pro/MedicineSuggestBox'
import { useMembership, type Membership } from '../../pro/membership'
import { costOk, parseCost, parsePrice } from '../../pro/price'
import { PriceTrio } from '../../pro/PriceTrio'
import { ProPage } from '../../pro/ProPage'
import { BarcodeScanner } from '../../sell/BarcodeScanner'
import { isValidBarcode, normalizeBarcode, scanFeedback, unlockFeedback } from '../../sell/scan'

type Medicine = CatalogMedicine
type Mode = 'scan' | 'name'
/** A code that is not in this pharmacy's list: what the dictionary says about it. */
type Unknown = { code: string; medicine: Medicine | null; resolution: SuggestedBarcode | DisputedBarcode | UnknownBarcode | null }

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

/** Search this pharmacy's stock by brand name or active ingredient; a pick puts one box in the cart. */
function NameSearch({ pharmacyId, items, onPick }: { pharmacyId: string; items: SellItem[]; onPick: (item: SellItem) => void }) {
  const { t } = useI18n()
  const [query, setQuery] = useState('')
  const medicines = useMemo(() => items.map(asMedicine), [items])
  const byId = useMemo(() => new Map(items.map((i) => [i.medicine_id, i])), [items])
  const stockIds = useMemo(() => new Set(byId.keys()), [byId])
  if (items.length === 0) return <p className="text-sm text-slate">{t.sell.nameSearchEmptyStock}</p>
  return (
    <MedicineSuggestBox
      pharmacyId={pharmacyId}
      items={medicines}
      stockIds={stockIds}
      value={query}
      onChange={setQuery}
      onPick={(m) => {
        const item = byId.get(m.id)
        if (!item || item.quantity <= 0) return
        setQuery('')
        onPick(item)
      }}
      placeholder={t.sell.nameSearchPlaceholder}
      size="lg"
      idleHint={t.sell.nameSearchHint}
      noMatch={t.sell.nameSearchNoMatch}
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

const modeButton = (active: boolean) =>
  `inline-flex h-11 flex-1 items-center justify-center gap-2 rounded-control border px-3 text-sm font-medium ${
    active ? 'border-teal bg-teal-soft text-navy' : 'border-edge bg-white text-slate hover:border-teal'
  }`

type Done = { queued: boolean; total: number; change: number }

function Seller({ membership }: { membership: Membership }) {
  const { t } = useI18n()
  const tc = t.cart
  const pharmacyId = membership.pharmacy_id
  const manager = isManagerRole(membership.role)
  const [data, setData] = useState<SellData | null>(null)
  const [loadError, setLoadError] = useState<string | null>(null)
  const [version, setVersion] = useState(0)
  const [mode, setMode] = useState<Mode>('scan')
  const [scanning, setScanning] = useState(true)
  const [manual, setManual] = useState('')
  const [added, setAdded] = useState<string | null>(null)
  const [unknown, setUnknown] = useState<Unknown | null>(null)
  const [looking, setLooking] = useState(false)
  const [error, setError] = useState<string | null>(null)
  const [paying, setPaying] = useState(false)
  const [busy, setBusy] = useState(false)
  const [done, setDone] = useState<Done | null>(null)
  const cart = useCart(pharmacyId)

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
  const rights = { canEdit: data?.settings.can_edit_price ?? false, maxDiscount: data?.settings.max_discount ?? 0, manager }
  const sum = totals(cart.cart, items, rights)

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
  }

  const open = async (raw: string, fromCamera: boolean) => {
    const code = normalizeBarcode(raw)
    if (fromCamera) scanFeedback()
    setScanning(false)
    setAdded(null)
    setUnknown(null)
    setError(null)
    setDone(null)
    setManual('')
    if (!isValidBarcode(code)) return setError(t.pro.errors.invalid_barcode)
    const known = byCode.get(code)
    if (known) return put(known)
    if (data?.offline) return setError(tc.unknownOffline)
    setLooking(true)
    try {
      // The shared dictionary (045): a known code of a stocked medicine goes to the cart.
      const resolution = await resolveBarcode(pharmacyId, code)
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
    const sale = {
      key: cart.cart.key,
      pharmacyId,
      items: sum.lines.map((l) => ({
        medicine_id: l.medicine_id,
        quantity: l.quantity,
        ...(l.unit !== null && l.unit !== l.list ? { unit_price: l.unit } : {}),
      })),
      discount: sum.discount,
      payments,
      cashReceived,
    }
    try {
      const sent = await sellOrQueue(sale, { total: sum.total, lines: sum.lines.map((l) => ({ name: l.item.name, quantity: l.quantity })) })
      const cash = payments.find((p) => p.method === 'cash')?.amount ?? 0
      setDone({ queued: sent.queued, total: sum.total, change: cashReceived === null ? 0 : Math.round((cashReceived - cash) * 100) / 100 })
      cart.clear()
      setPaying(false)
      setAdded(null)
      reload()
    } catch (e) {
      // A refusal about one medicine names it.
      const id = (e as { details?: string | null }).details
      const name = id ? items.get(id)?.name : undefined
      setError(name ? `${name}: ${proErrorMessage(e, t)}` : proErrorMessage(e, t))
      reload()
    } finally {
      setBusy(false)
    }
  }

  const choose = (next: Mode) => {
    unlockFeedback()
    setMode(next)
    setUnknown(null)
    setAdded(null)
    setError(null)
    setDone(null)
    setScanning(true)
  }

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

  const methods = data.settings.methods.filter((m) => m.enabled)
  const problem =
    sum.problem === 'discount' ? tc.belowZero : sum.problem === 'raise' ? tc.raiseNotAllowed : sum.problem === 'limit' ? t.pro.errors.discount_too_high : null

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
        </section>
      )}

      {paying && sum.problem === null ? (
        <PaymentStep total={sum.total} methods={methods} busy={busy} error={error} onBack={() => setPaying(false)} onConfirm={(p, c) => void sell(p, c)} />
      ) : (
        <>
          <div role="group" aria-label={t.sell.modeLabel} className="flex gap-2">
            <button type="button" aria-pressed={mode === 'scan'} className={modeButton(mode === 'scan')} onClick={() => choose('scan')}>
              <ScanBarcode size={18} aria-hidden="true" />
              {t.sell.modeScan}
            </button>
            <button type="button" aria-pressed={mode === 'name'} className={modeButton(mode === 'name')} onClick={() => choose('name')}>
              <Search size={18} aria-hidden="true" />
              {t.sell.modeName}
            </button>
          </div>

          {mode === 'name' && <NameSearch pharmacyId={pharmacyId} items={data.items} onPick={put} />}

          {mode === 'scan' && (
            <section className="flex flex-col gap-3">
              {scanning ? (
                <BarcodeScanner onScan={(text) => void open(text, true)} />
              ) : (
                <Button variant="secondary" className="h-12 w-full" onClick={() => choose('scan')}>
                  <Plus size={20} aria-hidden="true" />
                  {tc.scanNext}
                </Button>
              )}
              <Form
                className="flex items-end gap-2"
                onSubmit={(e) => {
                  e.preventDefault()
                  void open(manual, false)
                }}
              >
                <div className="flex-1">
                  <TextField
                    label={t.sell.manualLabel}
                    inputMode="numeric"
                    dir="ltr"
                    autoComplete="off"
                    placeholder="6118000000017"
                    value={manual}
                    onChange={(e) => setManual(e.target.value)}
                  />
                </div>
                <Button type="submit" variant="secondary" disabled={manual.trim() === ''}>
                  {t.sell.search}
                </Button>
              </Form>
            </section>
          )}

          {looking && (
            <p className="inline-flex items-center gap-2 text-slate">
              <LoaderCircle size={18} aria-hidden="true" className="motion-safe:animate-spin" />
              {t.common.loading}
            </p>
          )}
          {added && (
            <p role="status" className="inline-flex items-center gap-2 text-sm font-semibold text-teal-dark">
              <CircleCheck size={16} aria-hidden="true" />
              <Template text={tc.added} values={{ name: <bdi dir="ltr">{added}</bdi> }} />
            </p>
          )}
          {error && <Alert kind="error">{error}</Alert>}

          {unknown && (
            <section className="flex flex-col gap-3 rounded-card border border-edge bg-white p-4">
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
                  <Button variant="secondary" onClick={() => choose('name')} className="w-full">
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
              <CartView
                sum={sum}
                cartDiscount={cart.cart.discount}
                percent={cart.cart.percent}
                canEdit={rights.canEdit}
                maxDiscount={rights.maxDiscount}
                manager={manager}
                actions={cart}
              />
              {problem && <Alert kind="error">{problem}</Alert>}
              <Button
                className="h-16 w-full text-xl"
                loading={busy}
                loadingLabel={tc.selling}
                disabled={sum.problem !== null}
                onClick={() => void sell([{ method: 'cash', amount: sum.total }], null)}
              >
                {tc.quickCash} · <Price value={sum.total} />
              </Button>
              <Button variant="secondary" className="h-12 w-full" disabled={sum.problem !== null || busy} onClick={() => setPaying(true)}>
                {tc.pay}
              </Button>
              <Button variant="secondary" className="self-center" disabled={busy} onClick={() => window.confirm(tc.clearConfirm) && cart.clear()}>
                {tc.clear} (<Num value={sum.lines.length} />)
              </Button>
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
  return (
    <ProPage title={t.sell.title} icon={ScanBarcode} width="narrow">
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
