import { CircleX, FileUp, Minus, PackagePlus, Plus, Search, Trash2, TriangleAlert } from 'lucide-react'
import { useEffect, useMemo, useState, type FormEvent } from 'react'
import { Link } from 'react-router'
import { Alert, Button, TextField } from '../components/Form'
import { Num } from '../components/Numbers'
import { Plural } from '../components/Template'
import { useI18n } from '../i18n/context'
import { matchesQuery } from '../lib/search'
import {
  addMedicine,
  adjustStock,
  getPharmacyCatalog,
  getStock,
  removeFromStock,
  setStock as setStockQuantity,
  subscribeStock,
  type CatalogMedicine,
  type StockItem,
} from '../data'
import { settle } from '../lib/settle'
import { proErrorMessage } from './errors'
import { LOW_STOCK_THRESHOLD } from './stockLevels'

/** At or below this quantity a medicine is shown as "low". */
export { LOW_STOCK_THRESHOLD } from './stockLevels'
const MAX_QUANTITY = 100000

type Medicine = CatalogMedicine
export type StockFilter = 'all' | 'low' | 'out'
type Filter = StockFilter

// Errors are logged by the data layer; the list stays as it was (empty on first load).
const fetchStock = (pharmacyId: string): Promise<StockItem[]> => getStock(pharmacyId).catch(() => [])
const fetchCatalog = (pharmacyId: string): Promise<Medicine[]> => getPharmacyCatalog(pharmacyId).catch(() => [])

function matches(m: Medicine, query: string): boolean {
  return matchesQuery(query, [m.name, m.dci, m.form, m.barcode])
}

function levelOf(quantity: number): 'out' | 'low' | 'ok' {
  if (quantity <= 0) return 'out'
  if (quantity <= LOW_STOCK_THRESHOLD) return 'low'
  return 'ok'
}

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
      <bdi dir="ltr" className="max-w-full font-medium leading-snug break-words">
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
  'h-10 w-20 rounded-control border border-edge bg-white px-2 text-center tabular-nums focus-visible:border-navy focus-visible:outline-2 focus-visible:outline-offset-0 focus-visible:outline-navy'
const iconButtonClass =
  'flex size-10 shrink-0 items-center justify-center rounded-control border border-edge bg-white text-navy hover:border-teal hover:bg-teal-soft disabled:cursor-not-allowed disabled:opacity-50'

function parseQuantity(text: string): number | null {
  if (!/^\d+$/.test(text.trim())) return null
  const n = Number(text.trim())
  return n <= MAX_QUANTITY ? n : null
}

/** Owner row control: − / number (typed directly, saved on Enter or blur) / +. */
function QuantityControl({
  item,
  busy,
  onAdjust,
  onSet,
}: {
  item: StockItem
  busy: boolean
  onAdjust: (delta: number) => void
  onSet: (quantity: number) => void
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
        disabled={busy || item.quantity <= 0}
        onClick={() => onAdjust(-1)}
      >
        <Minus size={18} aria-hidden="true" />
      </button>
      <input
        type="text"
        inputMode="numeric"
        aria-label={`${t.pro.stock.quantity} — ${name}`}
        className={qtyInputClass}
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
        aria-label={`${t.pro.stock.increase} — ${name}`}
        disabled={busy || item.quantity >= MAX_QUANTITY}
        onClick={() => onAdjust(1)}
      >
        <Plus size={18} aria-hidden="true" />
      </button>
    </div>
  )
}

/** Owner: pick a catalog medicine not yet in stock, with a starting quantity. */
function AddFromCatalog({
  catalog,
  stockIds,
  onAdd,
  onCreateNew,
}: {
  catalog: Medicine[]
  stockIds: Set<string>
  onAdd: (medicineId: string, quantity: number) => Promise<boolean>
  onCreateNew: (name: string) => void
}) {
  const { t } = useI18n()
  const [query, setQuery] = useState('')
  const [selected, setSelected] = useState<Medicine | null>(null)
  const [quantity, setQuantity] = useState('')
  const [busy, setBusy] = useState(false)

  const results = useMemo(
    () => (query.trim() ? catalog.filter((m) => !stockIds.has(m.id) && matches(m, query)).slice(0, 8) : []),
    [catalog, stockIds, query],
  )

  const submit = async (event: FormEvent) => {
    event.preventDefault()
    const n = parseQuantity(quantity)
    if (!selected || n === null) return
    setBusy(true)
    const ok = await onAdd(selected.id, n)
    setBusy(false)
    if (ok) {
      setSelected(null)
      setQuery('')
      setQuantity('')
    }
  }

  if (selected) {
    return (
      <form onSubmit={submit} className="flex flex-col gap-3">
        <div className="flex items-center justify-between gap-3 rounded-control border border-teal bg-teal-soft p-3">
          <MedicineLabel m={selected} />
          <button type="button" className="text-sm text-navy underline" onClick={() => setSelected(null)}>
            {t.pro.stock.change}
          </button>
        </div>
        <TextField
          label={t.pro.stock.quantity}
          inputMode="numeric"
          dir="ltr"
          required
          autoFocus
          value={quantity}
          onChange={(e) => setQuantity(e.target.value.replace(/\D/g, '').slice(0, 6))}
        />
        <div>
          <Button type="submit" loading={busy} loadingLabel={t.pro.adding} disabled={parseQuantity(quantity) === null}>
            <PackagePlus size={18} aria-hidden="true" />
            {t.pro.stock.addToStock}
          </Button>
        </div>
      </form>
    )
  }

  return (
    <div className="flex flex-col gap-2">
      <TextField
        label={t.pro.stock.searchCatalog}
        type="search"
        autoComplete="off"
        placeholder={t.pro.stock.searchCatalogPlaceholder}
        value={query}
        onChange={(e) => setQuery(e.target.value)}
      />
      {query.trim() !== '' && (
        <ul className="flex flex-col divide-y divide-edge rounded-control border border-edge">
          {results.map((m) => (
            <li key={m.id}>
              <button
                type="button"
                className="flex w-full items-center justify-between gap-3 px-3 py-2 text-start hover:bg-teal-soft"
                onClick={() => setSelected(m)}
              >
                <MedicineLabel m={m} />
                <Plus size={18} aria-hidden="true" className="shrink-0 text-navy" />
              </button>
            </li>
          ))}
          <li>
            <button
              type="button"
              className="w-full px-3 py-2 text-start text-sm text-navy underline hover:bg-teal-soft"
              onClick={() => onCreateNew(query.trim())}
            >
              {results.length === 0 ? t.pro.stock.notInCatalog : t.pro.stock.notInList}
            </button>
          </li>
        </ul>
      )}
    </div>
  )
}

/** Owner: medicine missing from the shared catalog. */
function NewMedicineForm({
  initialName,
  onCreate,
  onCancel,
}: {
  initialName: string
  onCreate: (input: { name: string; dci: string; form: string; barcode: string; quantity: number }) => Promise<boolean>
  onCancel: () => void
}) {
  const { t } = useI18n()
  const [name, setName] = useState(initialName)
  const [dci, setDci] = useState('')
  const [form, setForm] = useState('')
  const [barcode, setBarcode] = useState('')
  const [quantity, setQuantity] = useState('')
  const [busy, setBusy] = useState(false)

  const submit = async (event: FormEvent) => {
    event.preventDefault()
    const n = parseQuantity(quantity)
    if (n === null) return
    setBusy(true)
    await onCreate({ name, dci, form, barcode, quantity: n })
    setBusy(false)
  }

  return (
    <form onSubmit={submit} className="flex flex-col gap-3">
      <h3 className="font-semibold">{t.pro.stock.newMedicineTitle}</h3>
      <TextField label={t.pro.stock.medicineName} dir="ltr" required minLength={2} maxLength={200} value={name} onChange={(e) => setName(e.target.value)} hint={t.pro.stock.medicineNameHint} />
      <TextField label={t.pro.stock.dci} dir="ltr" value={dci} onChange={(e) => setDci(e.target.value)} hint={t.pro.stock.dciHint} />
      <TextField label={t.pro.stock.form} dir="ltr" value={form} onChange={(e) => setForm(e.target.value)} hint={t.pro.stock.formHint} />
      <TextField
        label={t.pro.stock.barcode}
        dir="ltr"
        inputMode="numeric"
        autoComplete="off"
        value={barcode}
        onChange={(e) => setBarcode(e.target.value)}
        hint={t.pro.stock.barcodeHint}
      />
      <TextField
        label={t.pro.stock.quantity}
        dir="ltr"
        inputMode="numeric"
        required
        value={quantity}
        onChange={(e) => setQuantity(e.target.value.replace(/\D/g, '').slice(0, 6))}
      />
      <div className="flex flex-wrap gap-2">
        <Button type="submit" loading={busy} loadingLabel={t.pro.adding} disabled={parseQuantity(quantity) === null}>
          <PackagePlus size={18} aria-hidden="true" />
          {t.pro.stock.addToStock}
        </Button>
        <Button type="button" variant="secondary" onClick={onCancel}>
          {t.pro.stock.cancel}
        </Button>
      </div>
    </form>
  )
}

/** Stock tab. The owner edits; a worker only reads (sales come later, by barcode). */
export function StockPanel({
  pharmacyId,
  canEdit,
  filter: controlledFilter,
  onFilterChange,
}: {
  pharmacyId: string
  canEdit: boolean
  /** Optional: filter kept by the parent (e.g. in the URL, so the summary can open "low"). */
  filter?: Filter
  onFilterChange?: (filter: Filter) => void
}) {
  const { t } = useI18n()
  const [items, setItems] = useState<StockItem[] | null>(null)
  const [catalog, setCatalog] = useState<Medicine[]>([])
  const [query, setQuery] = useState('')
  const [localFilter, setLocalFilter] = useState<Filter>('all')
  const filter = controlledFilter ?? localFilter
  const setFilter = onFilterChange ?? setLocalFilter
  const [busyId, setBusyId] = useState<string | null>(null)
  const [error, setError] = useState<string | null>(null)
  const [notice, setNotice] = useState<string | null>(null)
  const [newName, setNewName] = useState<string | null>(null)

  useEffect(() => {
    let active = true
    const apply = (list: StockItem[]) => {
      if (active) setItems(list)
    }
    fetchStock(pharmacyId).then(apply)
    // Changes by another device (or a sale) appear live. A file import sends one event
    // per row: reload once when they stop arriving.
    let timer: ReturnType<typeof setTimeout> | undefined
    const unsubscribe = subscribeStock(pharmacyId, () => {
      clearTimeout(timer)
      timer = setTimeout(() => void fetchStock(pharmacyId).then(apply), 400)
    })
    return () => {
      active = false
      clearTimeout(timer)
      unsubscribe()
    }
  }, [pharmacyId])

  useEffect(() => {
    let active = true
    fetchCatalog(pharmacyId).then((list) => {
      if (active) setCatalog(list)
    })
    return () => {
      active = false
    }
  }, [pharmacyId])

  const reload = async () => setItems(await fetchStock(pharmacyId))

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

  const addFromCatalog = async (medicineId: string, quantity: number) => {
    const res = await run<number>('add', () => settle(setStockQuantity(pharmacyId, medicineId, quantity)))
    if (res === undefined) return false
    const m = catalog.find((c) => c.id === medicineId)
    if (m) setNotice(t.pro.stock.addedNotice.replace('{name}', m.name))
    await reload()
    return true
  }

  const createMedicine = async (input: { name: string; dci: string; form: string; barcode: string; quantity: number }) => {
    const res = await run<{ id: string; name: string }>('add', () => settle(addMedicine(pharmacyId, input)))
    if (res === undefined) return false
    setNotice(t.pro.stock.addedNotice.replace('{name}', res.name))
    setNewName(null)
    setCatalog(await fetchCatalog(pharmacyId))
    await reload()
    return true
  }

  const stockIds = useMemo(() => new Set((items ?? []).map((i) => i.medicine_id)), [items])
  const counts = useMemo(() => {
    const list = items ?? []
    return {
      all: list.length,
      low: list.filter((i) => levelOf(i.quantity) === 'low').length,
      out: list.filter((i) => levelOf(i.quantity) === 'out').length,
    }
  }, [items])
  // The stock list only has shared barcodes; the catalog also has the pharmacy's own.
  const barcodes = useMemo(() => new Map(catalog.map((m) => [m.id, m.barcode])), [catalog])
  const visible = useMemo(
    () =>
      (items ?? []).filter(
        (i) =>
          (filter === 'all' || levelOf(i.quantity) === filter) &&
          matches({ ...i.medicine, barcode: i.medicine.barcode ?? barcodes.get(i.medicine_id) ?? null }, query),
      ),
    [items, filter, query, barcodes],
  )

  const filters: { key: Filter; label: string }[] = [
    { key: 'all', label: t.pro.stock.filterAll },
    { key: 'low', label: t.pro.stock.filterLow },
    { key: 'out', label: t.pro.stock.filterOut },
  ]

  return (
    <div className="flex flex-col gap-4">
      {canEdit && (
        <section className="flex flex-col gap-3 rounded-card border border-edge bg-white p-4">
          <h2 className="text-sm font-semibold text-slate">{t.pro.stock.addTitle}</h2>
          {newName === null ? (
            <AddFromCatalog catalog={catalog} stockIds={stockIds} onAdd={addFromCatalog} onCreateNew={setNewName} />
          ) : (
            <NewMedicineForm initialName={newName} onCreate={createMedicine} onCancel={() => setNewName(null)} />
          )}
          {notice && <Alert kind="success">{notice}</Alert>}
        </section>
      )}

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
      {error && <Alert kind="error">{error}</Alert>}

      <section className="flex flex-col gap-3 rounded-card border border-edge bg-white p-4">
        <div className="flex items-center justify-between gap-2">
          <h2 className="text-sm font-semibold text-slate">{t.pro.stock.listTitle}</h2>
          {items && (
            <span className="text-sm text-slate">
              <Plural n={counts.all} forms={t.pro.stock.medicineCount} />
            </span>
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

        {items === null ? (
          <p className="text-sm text-slate">{t.common.loading}</p>
        ) : items.length === 0 ? (
          <p className="text-sm text-slate">{canEdit ? t.pro.stock.emptyOwner : t.pro.stock.emptyWorker}</p>
        ) : visible.length === 0 ? (
          <p className="text-sm text-slate">{t.pro.stock.noMatch}</p>
        ) : (
          <ul className="flex flex-col divide-y divide-edge">
            {visible.map((item) => (
              <li
                key={item.medicine_id}
                className="flex flex-col gap-2 py-3 sm:flex-row sm:items-center sm:justify-between sm:gap-4"
              >
                <div className="flex w-full min-w-0 flex-col items-start gap-1 sm:w-auto sm:flex-1">
                  <MedicineLabel m={item.medicine} />
                  <StockBadge quantity={item.quantity} />
                </div>
                {canEdit ? (
                  <div className="flex items-center gap-2">
                    <QuantityControl
                      item={item}
                      busy={busyId === item.medicine_id}
                      onAdjust={(d) => void adjust(item.medicine_id, d)}
                      onSet={(q) => void setStock(item.medicine_id, q)}
                    />
                    <button
                      type="button"
                      className={iconButtonClass}
                      aria-label={`${t.pro.stock.remove} — ${item.medicine.name}`}
                      title={t.pro.stock.remove}
                      disabled={busyId === item.medicine_id}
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
      </section>
    </div>
  )
}
