import { CircleX, Link2, LoaderCircle, Minus, PackagePlus, Pill, Plus, ScanBarcode, Search, TriangleAlert } from 'lucide-react'
import { useCallback, useEffect, useMemo, useState, type FormEvent } from 'react'
import { Link } from 'react-router'
import { Alert, Button, Form, TextField } from '../../components/Form'
import { Ltr, Num } from '../../components/Numbers'
import { Plural, Template } from '../../components/Template'
import { useI18n } from '../../i18n/context'
import { MedicineSuggestBox } from '../../pro/MedicineSuggestBox'
import {
  addStockBatch,
  getMedicineBatches,
  getMedicineByBarcode,
  getPharmacyCatalog,
  getStock,
  getStockExpirySummary,
  getStockQuantity,
  linkBarcode,
  sellMedicine,
  type CatalogMedicine,
} from '../../data'
import { expiryProblem } from '../../lib/expiry'
import { ExpiryField } from '../../pro/ExpiryField'
import { proErrorMessage } from '../../pro/errors'
import { costOk, parseCost, parsePrice, priceText } from '../../pro/price'
import { CostField } from '../../pro/CostField'
import { PriceField } from '../../pro/PriceField'
import { ProPage } from '../../pro/ProPage'
import { useMembership, type Membership } from '../../pro/membership'
import { LOW_STOCK_THRESHOLD } from '../../pro/stockLevels'
import { BarcodeScanner } from '../../sell/BarcodeScanner'
import { isValidBarcode, normalizeBarcode, scanFeedback, unlockFeedback } from '../../sell/scan'

type Medicine = CatalogMedicine

/**
 * What is being sold. code = scanned / typed barcode, or null when picked by name.
 * quantity null = not in the stock list; otherwise the boxes that can be SOLD: expired boxes (034)
 * are left out of it (`expired` says how many there are, for the note under the quantity).
 */
type Lookup = { code: string | null; medicine: Medicine | null; quantity: number | null; expired: number }
type StockEntry = { quantity: number; expired: number; medicine: Medicine }
type Mode = 'scan' | 'name'

const MAX_SALE = 100
const linkClass = 'text-sm text-navy underline underline-offset-2'
const stepButton =
  'flex size-11 shrink-0 items-center justify-center rounded-control border border-edge bg-white text-navy hover:border-teal hover:bg-teal-soft disabled:cursor-not-allowed disabled:opacity-50'

/** Boxes in the stock list minus the expired ones (034); null when the medicine is not in the list. */
async function sellable(pharmacyId: string, medicineId: string): Promise<{ quantity: number | null; expired: number }> {
  const [total, batches] = await Promise.all([getStockQuantity(pharmacyId, medicineId), getMedicineBatches(pharmacyId, medicineId)])
  if (total === null) return { quantity: null, expired: 0 }
  const expired = batches.filter((b) => b.state === 'expired').reduce((n, b) => n + b.quantity, 0)
  return { quantity: Math.max(0, total - expired), expired }
}

async function lookup(pharmacyId: string, code: string): Promise<Lookup> {
  const medicine = await getMedicineByBarcode(pharmacyId, code)
  if (!medicine) return { code, medicine: null, quantity: null, expired: 0 }
  return { code, medicine, ...(await sellable(pharmacyId, medicine.id)) }
}

async function lookupById(pharmacyId: string, medicine: Medicine): Promise<Lookup> {
  return { code: null, medicine, ...(await sellable(pharmacyId, medicine.id)) }
}

/** This pharmacy's stock list, for the search by name (members can read it). */
async function fetchStockList(pharmacyId: string): Promise<StockEntry[]> {
  const [stock, summary] = await Promise.all([getStock(pharmacyId), getStockExpirySummary(pharmacyId).catch(() => new Map())]) // sorted by name
  return stock.map((i) => {
    const expired = summary.get(i.medicine_id)?.expired ?? 0
    return { quantity: Math.max(0, i.quantity - expired), expired, medicine: i.medicine }
  })
}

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

function StockLine({ quantity, expired = 0 }: { quantity: number; expired?: number }) {
  const { t } = useI18n()
  const out = quantity <= 0
  const low = !out && quantity <= LOW_STOCK_THRESHOLD
  return (
    <p className="flex flex-wrap items-center gap-x-3 gap-y-1">
      <span className="text-sm text-slate">{t.sell.inStock}</span>
      <span className="text-2xl font-semibold tabular-nums">
        <Num value={quantity} />
      </span>
      {(out || low) && (
        <span className={`inline-flex items-center gap-1 text-sm font-medium ${out ? 'text-danger' : 'text-warn-ink'}`}>
          {out ? <CircleX size={16} aria-hidden="true" /> : <TriangleAlert size={16} aria-hidden="true" />}
          {out ? t.pro.stock.out : t.pro.stock.low}
        </span>
      )}
      {expired > 0 && (
        <span className="inline-flex items-center gap-1 text-sm font-medium text-danger">
          <CircleX size={16} aria-hidden="true" />
          <Template text={t.expiry.sellExpired} values={{ boxes: <Num value={expired} /> }} />
        </span>
      )}
    </p>
  )
}

/** Medicine found and stocked: choose how many boxes, sell. */
function SaleCard({
  pharmacyId,
  lookup: found,
  onSold,
}: {
  pharmacyId: string
  lookup: Lookup & { medicine: Medicine; quantity: number }
  onSold: (left: number, sold: number) => void
}) {
  const { t } = useI18n()
  const [count, setCount] = useState(1)
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<string | null>(null)
  const max = Math.min(found.quantity, MAX_SALE)

  const sell = async () => {
    setBusy(true)
    setError(null)
    let left: number
    try {
      left = (await sellMedicine(pharmacyId, found.medicine.id, count)).quantity
    } catch (error) {
      setBusy(false)
      setError(proErrorMessage(error, t))
      return
    }
    setBusy(false)
    onSold(left, count)
    setCount(1)
  }

  return (
    <div className="flex flex-col gap-4">
      <StockLine quantity={found.quantity} expired={found.expired} />
      {found.quantity > 0 ? (
        <>
          <div className="flex items-center gap-3">
            <span className="text-sm font-medium">{t.sell.boxes}</span>
            <div dir="ltr" className="flex items-center gap-2">
              <button type="button" className={stepButton} aria-label={t.pro.stock.decrease} disabled={count <= 1 || busy} onClick={() => setCount((c) => c - 1)}>
                <Minus size={18} aria-hidden="true" />
              </button>
              <span className="w-10 text-center text-xl font-semibold tabular-nums" aria-live="polite">
                <Num value={count} />
              </span>
              <button type="button" className={stepButton} aria-label={t.pro.stock.increase} disabled={count >= max || busy} onClick={() => setCount((c) => c + 1)}>
                <Plus size={18} aria-hidden="true" />
              </button>
            </div>
          </div>
          <Button onClick={sell} loading={busy} loadingLabel={t.sell.selling} className="h-14 w-full text-lg">
            <Plural n={count} forms={t.sell.sellBoxes} />
          </Button>
        </>
      ) : (
        <p className="text-sm">{t.sell.outOfStock}</p>
      )}
      {error && <Alert kind="error">{error}</Alert>}
    </div>
  )
}

/** Medicine known but not in this pharmacy's stock list: the owner can add it. */
function NotStocked({ pharmacyId, medicine, isOwner, onAdded }: { pharmacyId: string; medicine: Medicine; isOwner: boolean; onAdded: () => void }) {
  const { t } = useI18n()
  const [quantity, setQuantity] = useState('')
  const [expiresOn, setExpiresOn] = useState('')
  const [price, setPrice] = useState(priceText(medicine.official_price))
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
          <PriceField value={price} onChange={setPrice} official={medicine.official_price} />
          <CostField salePrice={price} value={cost} onChange={setCost} />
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

/** Unknown barcode: the owner links it to a catalog medicine that has no barcode yet. */
function LinkBarcode({ pharmacyId, code, onLinked }: { pharmacyId: string; code: string; onLinked: () => void }) {
  const { t } = useI18n()
  const [catalog, setCatalog] = useState<Medicine[] | null>(null)
  const [query, setQuery] = useState('')
  const [busyId, setBusyId] = useState<string | null>(null)
  const [error, setError] = useState<string | null>(null)

  useEffect(() => {
    let active = true
    getPharmacyCatalog(pharmacyId)
      .then((list) => list.filter((m) => !m.barcode))
      .catch(() => [] as Medicine[]) // logged by the data layer
      .then((list) => {
        if (active) setCatalog(list)
      })
    return () => {
      active = false
    }
  }, [pharmacyId])

  const stockIds = useMemo(() => new Set<string>(), [])

  const link = async (m: Medicine) => {
    setBusyId(m.id)
    setError(null)
    try {
      await linkBarcode(pharmacyId, m.id, code)
      setBusyId(null)
      onLinked()
    } catch (error) {
      setBusyId(null)
      setError(proErrorMessage(error, t))
    }
  }

  return (
    <div className="flex flex-col gap-3">
      <p className="text-sm">{t.sell.linkHelp}</p>
      {catalog === null ? (
        <p className="text-sm text-slate">{t.common.loading}</p>
      ) : (
        <MedicineSuggestBox
          pharmacyId={pharmacyId}
          items={catalog}
          stockIds={stockIds}
          value={query}
          onChange={setQuery}
          onPick={(m) => {
            if (busyId === null) void link(m)
          }}
          placeholder={t.sell.linkSearch}
          noMatch={
            <>
              {t.sell.linkNoMatch}{' '}
              <Link to="/pro" className={linkClass}>
                {t.sell.linkAddInStock}
              </Link>
            </>
          }
          renderEnd={(m) =>
            busyId === m.id ? (
              <LoaderCircle size={16} aria-hidden="true" className="animate-spin" />
            ) : (
              <span className="inline-flex items-center gap-1 text-navy">
                <Link2 size={16} aria-hidden="true" />
                {t.sell.link}
              </span>
            )
          }
        />
      )}
      {error && <Alert kind="error">{error}</Alert>}
    </div>
  )
}

/** Search this pharmacy's stock by brand name or active ingredient (no case, no accents). */
function StockSearch({ pharmacyId, onPick }: { pharmacyId: string; onPick: (entry: StockEntry) => void }) {
  const { t } = useI18n()
  const [list, setList] = useState<StockEntry[] | null>(null)
  const [failed, setFailed] = useState<string | null>(null)
  const [query, setQuery] = useState('')

  useEffect(() => {
    let active = true
    fetchStockList(pharmacyId).then(
      (entries) => {
        if (active) setList(entries)
      },
      (e: unknown) => {
        if (active) setFailed(proErrorMessage(e, t))
      },
    )
    return () => {
      active = false
    }
  }, [pharmacyId, t])

  const medicines = useMemo(() => (list ?? []).map((e) => e.medicine), [list])
  const byId = useMemo(() => new Map((list ?? []).map((e) => [e.medicine.id, e])), [list])
  // Everything in this list is in the pharmacy's stock (even at 0): it comes first, best sellers on top.
  const stockIds = useMemo(() => new Set(byId.keys()), [byId])

  return (
    <section className="flex flex-col gap-3">
      {failed ? (
        <Alert kind="error">{failed}</Alert>
      ) : list === null ? (
        <p className="text-sm text-slate">{t.common.loading}</p>
      ) : list.length === 0 ? (
        <p className="text-sm text-slate">{t.sell.nameSearchEmptyStock}</p>
      ) : (
        <MedicineSuggestBox
          pharmacyId={pharmacyId}
          items={medicines}
          stockIds={stockIds}
          value={query}
          onChange={setQuery}
          onPick={(m) => {
            const entry = byId.get(m.id)
            if (entry) onPick(entry)
          }}
          placeholder={t.sell.nameSearchPlaceholder}
          autoFocus
          size="lg"
          idleHint={t.sell.nameSearchHint}
          noMatch={t.sell.nameSearchNoMatch}
          renderEnd={(m) => {
            const quantity = byId.get(m.id)?.quantity ?? 0
            return (
              <span className={`inline-flex items-center gap-1 text-sm tabular-nums ${quantity <= 0 ? 'text-danger' : 'text-slate'}`}>
                {quantity <= 0 ? (
                  <>
                    <CircleX size={14} aria-hidden="true" />
                    {t.pro.stock.out}
                  </>
                ) : (
                  <Plural n={quantity} forms={t.sell.boxCount} />
                )}
              </span>
            )
          }}
        />
      )}
    </section>
  )
}

const modeButton = (active: boolean) =>
  `inline-flex h-11 flex-1 items-center justify-center gap-2 rounded-control border px-3 text-sm font-medium ${
    active ? 'border-teal bg-teal-soft text-navy' : 'border-edge bg-white text-slate hover:border-teal'
  }`

function Seller({ membership }: { membership: Membership }) {
  const { t } = useI18n()
  const pharmacyId = membership.pharmacy_id
  const isOwner = membership.role === 'owner'
  const [mode, setMode] = useState<Mode>('scan')
  const [scanning, setScanning] = useState(true)
  const [manual, setManual] = useState('')
  const [current, setCurrent] = useState<Lookup | null>(null)
  const [loading, setLoading] = useState(false)
  const [error, setError] = useState<string | null>(null)
  const [sold, setSold] = useState<{ name: string; count: number; left: number } | null>(null)

  const open = useCallback(
    async (raw: string, fromCamera: boolean) => {
      const code = normalizeBarcode(raw)
      if (fromCamera) scanFeedback()
      setScanning(false)
      setSold(null)
      setError(null)
      if (!isValidBarcode(code)) {
        setCurrent(null)
        setError(t.pro.errors.invalid_barcode)
        return
      }
      setLoading(true)
      try {
        setCurrent(await lookup(pharmacyId, code))
      } catch (e) {
        setCurrent(null)
        setError(proErrorMessage(e, t))
      } finally {
        setLoading(false)
      }
    },
    [pharmacyId, t],
  )

  const pick = (entry: StockEntry) => {
    setScanning(false)
    setSold(null)
    setError(null)
    setCurrent({ code: null, medicine: entry.medicine, quantity: entry.quantity, expired: entry.expired })
  }

  const refresh = async () => {
    if (!current) return
    if (current.code) return open(current.code, false)
    if (!current.medicine) return
    try {
      setCurrent(await lookupById(pharmacyId, current.medicine))
    } catch (e) {
      setError(proErrorMessage(e, t))
    }
  }

  /** Back to choosing a medicine, by camera / code or by name. */
  const choose = (next: Mode) => {
    unlockFeedback()
    setMode(next)
    setCurrent(null)
    setSold(null)
    setError(null)
    setManual('')
    setScanning(true)
  }

  return (
    <>
      {scanning && (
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
      )}

      {scanning && mode === 'name' && <StockSearch pharmacyId={pharmacyId} onPick={pick} />}

      {scanning && mode === 'scan' && (
        <section className="flex flex-col gap-3">
          <BarcodeScanner onScan={(text) => void open(text, true)} />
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

      {loading && (
        <p className="inline-flex items-center gap-2 text-slate">
          <LoaderCircle size={18} aria-hidden="true" className="motion-safe:animate-spin" />
          {t.common.loading}
        </p>
      )}
      {error && <Alert kind="error">{error}</Alert>}

      {sold && (
        <Alert kind="success">
          <Template
            text={t.sell.soldNotice}
            values={{
              boxes: <Plural n={sold.count} forms={t.sell.boxCount} />,
              name: <bdi dir="ltr">{sold.name}</bdi>,
              left: <Num value={sold.left} />,
            }}
          />
        </Alert>
      )}

      {current && !loading && (
        <section className="flex flex-col gap-4 rounded-card border border-edge bg-white p-4">
          {current.code && (
            <p className="text-xs text-slate">
              {t.sell.code} <Ltr className="font-medium text-navy">{current.code}</Ltr>
            </p>
          )}
          {current.medicine ? (
            <>
              <MedicineTitle m={current.medicine} />
              {current.quantity === null ? (
                <NotStocked pharmacyId={pharmacyId} medicine={current.medicine} isOwner={isOwner} onAdded={() => void refresh()} />
              ) : (
                <SaleCard
                  key={current.medicine.id}
                  pharmacyId={pharmacyId}
                  lookup={current as Lookup & { medicine: Medicine; quantity: number }}
                  onSold={(left, count) => {
                    setSold({ name: current.medicine!.name, count, left })
                    setCurrent({ ...current, quantity: left })
                  }}
                />
              )}
            </>
          ) : (
            <>
              <p className="inline-flex items-center gap-2 font-semibold text-warn-ink">
                <TriangleAlert size={18} aria-hidden="true" />
                <span className="text-navy">{t.sell.unknown}</span>
              </p>
              {isOwner && current.code ? (
                <LinkBarcode pharmacyId={pharmacyId} code={current.code} onLinked={() => void refresh()} />
              ) : (
                <p className="text-sm text-slate">{t.sell.askOwnerLink}</p>
              )}
              <div className="flex flex-col gap-2 border-t border-edge pt-3">
                {isOwner && <p className="text-sm text-slate">{t.sell.orSellByName}</p>}
                <Button variant={isOwner ? 'secondary' : 'primary'} onClick={() => choose('name')} className="w-full">
                  <Search size={18} aria-hidden="true" />
                  {t.sell.searchByNameAndSell}
                </Button>
              </div>
            </>
          )}
        </section>
      )}

      {!scanning && (
        <div className="flex flex-col gap-2 sm:flex-row">
          <Button variant="secondary" onClick={() => choose('scan')} className="h-12 flex-1">
            <ScanBarcode size={20} aria-hidden="true" />
            {t.sell.scanAnother}
          </Button>
          <Button variant="secondary" onClick={() => choose('name')} className="h-12 flex-1">
            <Search size={20} aria-hidden="true" />
            {t.sell.searchAnother}
          </Button>
        </div>
      )}
      {sold && current?.quantity === 0 && (
        <p className="inline-flex items-center gap-2 text-sm">
          <CircleX size={16} aria-hidden="true" className="shrink-0 text-danger" />
          {t.sell.nowUnavailable}
        </p>
      )}
    </>
  )
}

/** Sale by barcode or by name, for every active member. Code-split (loads the scanner). */
export default function SellPage() {
  const { t } = useI18n()
  const { membership, loading } = useMembership()
  return (
    <ProPage title={t.sell.title} icon={ScanBarcode} width="narrow">
      {loading ? (
        <p className="text-slate">{t.common.loading}</p>
      ) : !membership || membership.status !== 'active' ? (
        <p>{t.presence.notMember}</p>
      ) : (
        <Seller membership={membership} />
      )}
    </ProPage>
  )
}
