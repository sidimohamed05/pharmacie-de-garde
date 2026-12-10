import { ChevronLeft, ChevronRight, CircleX, Link2, LoaderCircle, Minus, PackagePlus, Pill, Plus, ScanBarcode, Search, TriangleAlert } from 'lucide-react'
import { useCallback, useEffect, useMemo, useState, type FormEvent } from 'react'
import { Link } from 'react-router'
import { Alert, Button, TextField } from '../../components/Form'
import { Ltr, Num } from '../../components/Numbers'
import { Plural, Template } from '../../components/Template'
import { useI18n } from '../../i18n/context'
import { matchesQuery } from '../../lib/search'
import { supabase } from '../../lib/supabase'
import { proErrorMessage } from '../../pro/errors'
import { useMembership, type Membership } from '../../pro/membership'
import { LOW_STOCK_THRESHOLD } from '../../pro/StockPanel'
import { BarcodeScanner } from '../../sell/BarcodeScanner'
import { isValidBarcode, normalizeBarcode, scanFeedback, unlockFeedback } from '../../sell/scan'

type Medicine = { id: string; name: string; dci: string | null; form: string | null; barcode: string | null }

/**
 * What is being sold. code = scanned / typed barcode, or null when picked by name.
 * quantity null = not in the stock list.
 */
type Lookup = { code: string | null; medicine: Medicine | null; quantity: number | null }
type StockEntry = { quantity: number; medicine: Medicine }
type Mode = 'scan' | 'name'

const MAX_SALE = 100
const linkClass = 'text-sm text-primary underline underline-offset-2'
const stepButton =
  'flex size-11 shrink-0 items-center justify-center rounded-md border border-line bg-surface text-fg hover:border-accent hover:bg-accent-soft disabled:cursor-not-allowed disabled:opacity-50'

async function lookup(pharmacyId: string, code: string): Promise<Lookup> {
  const { data: medicine, error } = await supabase
    .from('medicines')
    .select('id, name, dci, form, barcode')
    .eq('barcode', code)
    .maybeSingle()
  if (error) throw error
  if (!medicine) return { code, medicine: null, quantity: null }
  const { data: stock, error: stockError } = await supabase
    .from('inventory')
    .select('quantity')
    .eq('pharmacy_id', pharmacyId)
    .eq('medicine_id', medicine.id)
    .maybeSingle()
  if (stockError) throw stockError
  return { code, medicine: medicine as Medicine, quantity: stock ? (stock.quantity as number) : null }
}

async function lookupById(pharmacyId: string, medicine: Medicine): Promise<Lookup> {
  const { data, error } = await supabase
    .from('inventory')
    .select('quantity')
    .eq('pharmacy_id', pharmacyId)
    .eq('medicine_id', medicine.id)
    .maybeSingle()
  if (error) throw error
  return { code: null, medicine, quantity: data ? (data.quantity as number) : null }
}

/** This pharmacy's stock list, for the search by name (members can read it). */
async function fetchStockList(pharmacyId: string): Promise<StockEntry[]> {
  const { data, error } = await supabase
    .from('inventory')
    .select('quantity, medicine:medicines(id, name, dci, form, barcode)')
    .eq('pharmacy_id', pharmacyId)
  if (error) throw error
  return ((data as unknown as StockEntry[] | null) ?? []).sort(
    (a, b) => a.medicine.name.localeCompare(b.medicine.name) || (a.medicine.form ?? '').localeCompare(b.medicine.form ?? ''),
  )
}

function MedicineTitle({ m }: { m: Medicine }) {
  return (
    <div className="flex items-start gap-2">
      <Pill size={20} aria-hidden="true" className="mt-0.5 shrink-0 text-primary" />
      <div className="flex min-w-0 flex-col items-start">
        <bdi dir="ltr" className="max-w-full font-semibold">
          {m.name}
          {m.form && <span className="font-normal text-fg-muted"> · {m.form}</span>}
        </bdi>
        {m.dci && (
          <bdi dir="ltr" className="max-w-full text-sm text-fg-muted">
            {m.dci}
          </bdi>
        )}
      </div>
    </div>
  )
}

function StockLine({ quantity }: { quantity: number }) {
  const { t } = useI18n()
  const out = quantity <= 0
  const low = !out && quantity <= LOW_STOCK_THRESHOLD
  return (
    <p className="flex flex-wrap items-center gap-x-3 gap-y-1">
      <span className="text-sm text-fg-muted">{t.sell.inStock}</span>
      <span className="text-2xl font-semibold tabular-nums">
        <Num value={quantity} />
      </span>
      {(out || low) && (
        <span className={`inline-flex items-center gap-1 text-sm font-medium ${out ? 'text-closed' : 'text-warning'}`}>
          {out ? <CircleX size={16} aria-hidden="true" /> : <TriangleAlert size={16} aria-hidden="true" />}
          {out ? t.pro.stock.out : t.pro.stock.low}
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
    const { data, error } = await supabase.rpc('sell_medicine', {
      p_pharmacy_id: pharmacyId,
      p_medicine_id: found.medicine.id,
      p_quantity: count,
    })
    setBusy(false)
    if (error) {
      setError(proErrorMessage(error, t))
      return
    }
    onSold((data as { quantity: number }).quantity, count)
    setCount(1)
  }

  return (
    <div className="flex flex-col gap-4">
      <StockLine quantity={found.quantity} />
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
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<string | null>(null)

  const submit = async (event: FormEvent) => {
    event.preventDefault()
    setBusy(true)
    setError(null)
    const { error } = await supabase.rpc('set_stock', {
      p_pharmacy_id: pharmacyId,
      p_medicine_id: medicine.id,
      p_quantity: Number(quantity),
    })
    setBusy(false)
    if (error) setError(proErrorMessage(error, t))
    else onAdded()
  }

  return (
    <div className="flex flex-col gap-3">
      <p className="text-sm">{t.sell.notStocked}</p>
      {isOwner ? (
        <form onSubmit={submit} className="flex flex-col gap-3">
          <TextField
            label={t.pro.stock.quantity}
            inputMode="numeric"
            dir="ltr"
            required
            value={quantity}
            onChange={(e) => setQuantity(e.target.value.replace(/\D/g, '').slice(0, 6))}
          />
          <div>
            <Button type="submit" loading={busy} loadingLabel={t.pro.adding} disabled={quantity === ''}>
              <PackagePlus size={18} aria-hidden="true" />
              {t.pro.stock.addToStock}
            </Button>
          </div>
        </form>
      ) : (
        <p className="text-sm text-fg-muted">{t.sell.askOwnerStock}</p>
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
    supabase
      .from('medicines')
      .select('id, name, dci, form, barcode')
      .is('barcode', null)
      .order('name')
      .limit(5000)
      .then(({ data, error }) => {
        if (error) console.error('[link] catalog', error)
        if (active) setCatalog((data as Medicine[] | null) ?? [])
      })
    return () => {
      active = false
    }
  }, [])

  const results = useMemo(
    () => (catalog ?? []).filter((m) => matchesQuery(query, [m.name, m.dci, m.form])).slice(0, 8),
    [catalog, query],
  )

  const link = async (m: Medicine) => {
    setBusyId(m.id)
    setError(null)
    const { error } = await supabase.rpc('link_barcode', { p_pharmacy_id: pharmacyId, p_medicine_id: m.id, p_barcode: code })
    setBusyId(null)
    if (error) setError(proErrorMessage(error, t))
    else onLinked()
  }

  return (
    <div className="flex flex-col gap-3">
      <p className="text-sm">{t.sell.linkHelp}</p>
      <div className="relative">
        <Search size={18} aria-hidden="true" className="pointer-events-none absolute inset-y-0 start-3 my-auto text-fg-muted" />
        <input
          type="search"
          aria-label={t.sell.linkSearch}
          placeholder={t.sell.linkSearch}
          autoComplete="off"
          className="h-11 w-full rounded-md border border-line bg-surface ps-10 pe-3 placeholder:text-fg-muted focus-visible:border-primary focus-visible:outline-2 focus-visible:outline-offset-0 focus-visible:outline-primary"
          value={query}
          onChange={(e) => setQuery(e.target.value)}
        />
      </div>
      {catalog === null ? (
        <p className="text-sm text-fg-muted">{t.common.loading}</p>
      ) : query.trim() === '' ? null : results.length === 0 ? (
        <p className="text-sm text-fg-muted">
          {t.sell.linkNoMatch}{' '}
          <Link to="/pro" className={linkClass}>
            {t.sell.linkAddInStock}
          </Link>
        </p>
      ) : (
        <ul className="flex flex-col divide-y divide-line rounded-md border border-line">
          {results.map((m) => (
            <li key={m.id} className="flex items-center justify-between gap-3 px-3 py-2">
              <MedicineTitle m={m} />
              <Button variant="secondary" onClick={() => void link(m)} loading={busyId === m.id} disabled={busyId !== null} className="shrink-0">
                <Link2 size={16} aria-hidden="true" />
                {t.sell.link}
              </Button>
            </li>
          ))}
        </ul>
      )}
      {error && <Alert kind="error">{error}</Alert>}
    </div>
  )
}

/** Search this pharmacy's stock by brand name or active ingredient (no case, no accents). */
function StockSearch({ pharmacyId, onPick }: { pharmacyId: string; onPick: (entry: StockEntry) => void }) {
  const { t, dir } = useI18n()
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

  const results = useMemo(
    () => (list ?? []).filter((e) => matchesQuery(query, [e.medicine.name, e.medicine.dci])).slice(0, 30),
    [list, query],
  )
  const Chevron = dir === 'rtl' ? ChevronLeft : ChevronRight

  return (
    <section className="flex flex-col gap-3">
      <div className="relative">
        <Search size={18} aria-hidden="true" className="pointer-events-none absolute inset-y-0 start-3 my-auto text-fg-muted" />
        <input
          type="search"
          aria-label={t.sell.nameSearchLabel}
          placeholder={t.sell.nameSearchPlaceholder}
          autoComplete="off"
          autoFocus
          className="h-12 w-full rounded-md border border-line bg-surface ps-10 pe-3 placeholder:text-fg-muted focus-visible:border-primary focus-visible:outline-2 focus-visible:outline-offset-0 focus-visible:outline-primary"
          value={query}
          onChange={(e) => setQuery(e.target.value)}
        />
      </div>
      {failed ? (
        <Alert kind="error">{failed}</Alert>
      ) : list === null ? (
        <p className="text-sm text-fg-muted">{t.common.loading}</p>
      ) : list.length === 0 ? (
        <p className="text-sm text-fg-muted">{t.sell.nameSearchEmptyStock}</p>
      ) : query.trim() === '' ? (
        <p className="text-sm text-fg-muted">{t.sell.nameSearchHint}</p>
      ) : results.length === 0 ? (
        <p className="text-sm text-fg-muted">{t.sell.nameSearchNoMatch}</p>
      ) : (
        <ul className="flex flex-col divide-y divide-line rounded-md border border-line bg-surface">
          {results.map((e) => (
            <li key={e.medicine.id}>
              <button
                type="button"
                className="flex w-full items-center justify-between gap-3 px-3 py-3 text-start hover:bg-accent-soft"
                onClick={() => onPick(e)}
              >
                <MedicineTitle m={e.medicine} />
                <span className="flex shrink-0 items-center gap-2">
                  <span className={`text-sm tabular-nums ${e.quantity <= 0 ? 'text-closed' : 'text-fg-muted'}`}>
                    {e.quantity <= 0 ? (
                      <span className="inline-flex items-center gap-1">
                        <CircleX size={14} aria-hidden="true" />
                        {t.pro.stock.out}
                      </span>
                    ) : (
                      <Plural n={e.quantity} forms={t.sell.boxCount} />
                    )}
                  </span>
                  <Chevron size={18} aria-hidden="true" className="text-fg-muted" />
                </span>
              </button>
            </li>
          ))}
        </ul>
      )}
    </section>
  )
}

const modeButton = (active: boolean) =>
  `inline-flex h-11 flex-1 items-center justify-center gap-2 rounded-md border px-3 text-sm font-medium ${
    active ? 'border-accent bg-accent-soft text-fg' : 'border-line bg-surface text-fg-muted hover:border-accent'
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
    setCurrent({ code: null, medicine: entry.medicine, quantity: entry.quantity })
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
          <form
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
          </form>
        </section>
      )}

      {loading && (
        <p className="inline-flex items-center gap-2 text-fg-muted">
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
        <section className="flex flex-col gap-4 rounded-lg border border-line bg-surface p-4">
          {current.code && (
            <p className="text-xs text-fg-muted">
              {t.sell.code} <Ltr className="font-medium text-fg">{current.code}</Ltr>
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
              <p className="inline-flex items-center gap-2 font-semibold text-warning">
                <TriangleAlert size={18} aria-hidden="true" />
                <span className="text-fg">{t.sell.unknown}</span>
              </p>
              {isOwner && current.code ? (
                <LinkBarcode pharmacyId={pharmacyId} code={current.code} onLinked={() => void refresh()} />
              ) : (
                <p className="text-sm text-fg-muted">{t.sell.askOwnerLink}</p>
              )}
              <div className="flex flex-col gap-2 border-t border-line pt-3">
                {isOwner && <p className="text-sm text-fg-muted">{t.sell.orSellByName}</p>}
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
          <CircleX size={16} aria-hidden="true" className="shrink-0 text-closed" />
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
    <main className="mx-auto flex max-w-xl flex-col gap-4 px-4 py-6">
      <Link to="/pro" className={`self-start ${linkClass}`}>
        {t.presence.backToDashboard}
      </Link>
      <h1 className="inline-flex items-center gap-2 text-xl font-semibold">
        <ScanBarcode size={22} aria-hidden="true" className="text-primary" />
        {t.sell.title}
      </h1>
      {loading ? (
        <p className="text-fg-muted">{t.common.loading}</p>
      ) : !membership || membership.status !== 'active' ? (
        <p>{t.presence.notMember}</p>
      ) : (
        <Seller membership={membership} />
      )}
    </main>
  )
}
