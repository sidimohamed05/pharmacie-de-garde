import { CircleX, Minus, PackagePlus, Plus, Search, Trash2, TriangleAlert } from 'lucide-react'
import { useEffect, useMemo, useState, type FormEvent } from 'react'
import { Alert, Button, TextField } from '../components/Form'
import { Num } from '../components/Numbers'
import { Plural } from '../components/Template'
import { useI18n } from '../i18n/context'
import { matchesQuery } from '../lib/search'
import { supabase } from '../lib/supabase'
import { proErrorMessage } from './errors'
import { StockImport } from './StockImport'

/** At or below this quantity a medicine is shown as "low". */
export const LOW_STOCK_THRESHOLD = 5
const MAX_QUANTITY = 100000

type Medicine = { id: string; name: string; dci: string | null; form: string | null; barcode: string | null }
type StockItem = { medicine_id: string; quantity: number; medicine: Medicine }
export type StockFilter = 'all' | 'low' | 'out'
type Filter = StockFilter

async function fetchStock(pharmacyId: string): Promise<StockItem[]> {
  const { data, error } = await supabase
    .from('inventory')
    .select('medicine_id, quantity, medicine:medicines(id, name, dci, form, barcode)')
    .eq('pharmacy_id', pharmacyId)
  if (error) console.error('[stock]', error)
  const list = (data as StockItem[] | null) ?? []
  return list.sort((a, b) => a.medicine.name.localeCompare(b.medicine.name) || (a.medicine.form ?? '').localeCompare(b.medicine.form ?? ''))
}

async function fetchCatalog(): Promise<Medicine[]> {
  const { data, error } = await supabase.from('medicines').select('id, name, dci, form, barcode').order('name').limit(2000)
  if (error) console.error('[catalog]', error)
  return (data as Medicine[] | null) ?? []
}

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
    <span className={`inline-flex items-center gap-1 text-xs font-medium ${level === 'out' ? 'text-closed' : 'text-warning'}`}>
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
        {m.form && <span className="font-normal text-fg-muted"> · {m.form}</span>}
      </bdi>
      {m.dci && (
        <bdi dir="ltr" className="max-w-full text-sm leading-snug break-words text-fg-muted">
          {m.dci}
        </bdi>
      )}
    </span>
  )
}

const qtyInputClass =
  'h-10 w-20 rounded-md border border-line bg-surface px-2 text-center tabular-nums focus-visible:border-primary focus-visible:outline-2 focus-visible:outline-offset-0 focus-visible:outline-primary'
const iconButtonClass =
  'flex size-10 shrink-0 items-center justify-center rounded-md border border-line bg-surface text-fg hover:border-accent hover:bg-accent-soft disabled:cursor-not-allowed disabled:opacity-50'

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
        <div className="flex items-center justify-between gap-3 rounded-md border border-accent bg-accent-soft p-3">
          <MedicineLabel m={selected} />
          <button type="button" className="text-sm text-primary underline" onClick={() => setSelected(null)}>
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
        <ul className="flex flex-col divide-y divide-line rounded-md border border-line">
          {results.map((m) => (
            <li key={m.id}>
              <button
                type="button"
                className="flex w-full items-center justify-between gap-3 px-3 py-2 text-start hover:bg-accent-soft"
                onClick={() => setSelected(m)}
              >
                <MedicineLabel m={m} />
                <Plus size={18} aria-hidden="true" className="shrink-0 text-primary" />
              </button>
            </li>
          ))}
          <li>
            <button
              type="button"
              className="w-full px-3 py-2 text-start text-sm text-primary underline hover:bg-accent-soft"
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
    const channel = supabase
      .channel(`stock-${pharmacyId}`)
      .on(
        'postgres_changes',
        { event: '*', schema: 'public', table: 'inventory', filter: `pharmacy_id=eq.${pharmacyId}` },
        () => {
          clearTimeout(timer)
          timer = setTimeout(() => void fetchStock(pharmacyId).then(apply), 400)
        },
      )
      .subscribe()
    return () => {
      active = false
      clearTimeout(timer)
      void supabase.removeChannel(channel)
    }
  }, [pharmacyId])

  useEffect(() => {
    if (!canEdit) return
    let active = true
    fetchCatalog().then((list) => {
      if (active) setCatalog(list)
    })
    return () => {
      active = false
    }
  }, [canEdit])

  const reload = async () => setItems(await fetchStock(pharmacyId))

  const setQuantityLocally = (medicineId: string, quantity: number) =>
    setItems((list) => list?.map((i) => (i.medicine_id === medicineId ? { ...i, quantity } : i)) ?? null)

  const run = async <T,>(id: string, call: () => PromiseLike<{ data: unknown; error: unknown }>): Promise<T | undefined> => {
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
    const q = await run<number>(medicineId, () =>
      supabase.rpc('adjust_stock', { p_pharmacy_id: pharmacyId, p_medicine_id: medicineId, p_delta: delta }),
    )
    if (typeof q === 'number') setQuantityLocally(medicineId, q)
  }

  const setStock = async (medicineId: string, quantity: number) => {
    const q = await run<number>(medicineId, () =>
      supabase.rpc('set_stock', { p_pharmacy_id: pharmacyId, p_medicine_id: medicineId, p_quantity: quantity }),
    )
    if (typeof q === 'number') setQuantityLocally(medicineId, q)
  }

  const remove = async (item: StockItem) => {
    if (!window.confirm(t.pro.stock.removeConfirm.replace('{name}', item.medicine.name))) return
    const res = await run<null>(item.medicine_id, () =>
      supabase.rpc('remove_from_stock', { p_pharmacy_id: pharmacyId, p_medicine_id: item.medicine_id }),
    )
    if (res !== undefined) setItems((list) => list?.filter((i) => i.medicine_id !== item.medicine_id) ?? null)
  }

  const addFromCatalog = async (medicineId: string, quantity: number) => {
    const res = await run<number>('add', () =>
      supabase.rpc('set_stock', { p_pharmacy_id: pharmacyId, p_medicine_id: medicineId, p_quantity: quantity }),
    )
    if (res === undefined) return false
    const m = catalog.find((c) => c.id === medicineId)
    if (m) setNotice(t.pro.stock.addedNotice.replace('{name}', m.name))
    await reload()
    return true
  }

  const createMedicine = async (input: { name: string; dci: string; form: string; barcode: string; quantity: number }) => {
    const res = await run<{ id: string; name: string }>('add', () =>
      supabase.rpc('add_medicine', {
        p_pharmacy_id: pharmacyId,
        p_name: input.name,
        p_dci: input.dci,
        p_form: input.form,
        p_barcode: input.barcode,
        p_quantity: input.quantity,
      }),
    )
    if (res === undefined) return false
    setNotice(t.pro.stock.addedNotice.replace('{name}', res.name))
    setNewName(null)
    setCatalog(await fetchCatalog())
    await reload()
    return true
  }

  const stockIds = useMemo(() => new Set((items ?? []).map((i) => i.medicine_id)), [items])
  const stockQuantities = useMemo(() => new Map((items ?? []).map((i) => [i.medicine_id, i.quantity])), [items])

  const afterImport = async () => {
    const [list, medicines] = await Promise.all([fetchStock(pharmacyId), fetchCatalog()])
    setItems(list)
    setCatalog(medicines)
  }
  const counts = useMemo(() => {
    const list = items ?? []
    return {
      all: list.length,
      low: list.filter((i) => levelOf(i.quantity) === 'low').length,
      out: list.filter((i) => levelOf(i.quantity) === 'out').length,
    }
  }, [items])
  const visible = useMemo(
    () => (items ?? []).filter((i) => (filter === 'all' || levelOf(i.quantity) === filter) && matches(i.medicine, query)),
    [items, filter, query],
  )

  const filters: { key: Filter; label: string }[] = [
    { key: 'all', label: t.pro.stock.filterAll },
    { key: 'low', label: t.pro.stock.filterLow },
    { key: 'out', label: t.pro.stock.filterOut },
  ]

  return (
    <div className="flex flex-col gap-4">
      {canEdit && (
        <section className="flex flex-col gap-3 rounded-lg border border-line bg-surface p-4">
          <h2 className="text-sm font-semibold text-fg-muted">{t.pro.stock.addTitle}</h2>
          {newName === null ? (
            <AddFromCatalog catalog={catalog} stockIds={stockIds} onAdd={addFromCatalog} onCreateNew={setNewName} />
          ) : (
            <NewMedicineForm initialName={newName} onCreate={createMedicine} onCancel={() => setNewName(null)} />
          )}
          {notice && <Alert kind="success">{notice}</Alert>}
        </section>
      )}

      {canEdit && <StockImport pharmacyId={pharmacyId} catalog={catalog} stock={stockQuantities} onImported={afterImport} />}

      {!canEdit && <Alert kind="info">{t.pro.stock.readOnly}</Alert>}
      {error && <Alert kind="error">{error}</Alert>}

      <section className="flex flex-col gap-3 rounded-lg border border-line bg-surface p-4">
        <div className="flex items-center justify-between gap-2">
          <h2 className="text-sm font-semibold text-fg-muted">{t.pro.stock.listTitle}</h2>
          {items && (
            <span className="text-sm text-fg-muted">
              <Plural n={counts.all} forms={t.pro.stock.medicineCount} />
            </span>
          )}
        </div>

        <div className="relative">
          <Search size={18} aria-hidden="true" className="pointer-events-none absolute inset-y-0 start-3 my-auto text-fg-muted" />
          <input
            type="search"
            aria-label={t.pro.stock.searchStock}
            placeholder={t.pro.stock.searchStock}
            className="h-11 w-full rounded-md border border-line bg-surface ps-10 pe-3 placeholder:text-fg-muted focus-visible:border-primary focus-visible:outline-2 focus-visible:outline-offset-0 focus-visible:outline-primary"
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
              className={`inline-flex h-9 items-center gap-2 rounded-md border px-3 text-sm font-medium ${
                filter === f.key ? 'border-accent bg-accent-soft text-fg' : 'border-line bg-surface text-fg-muted hover:border-accent'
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
          <p className="text-sm text-fg-muted">{t.common.loading}</p>
        ) : items.length === 0 ? (
          <p className="text-sm text-fg-muted">{canEdit ? t.pro.stock.emptyOwner : t.pro.stock.emptyWorker}</p>
        ) : visible.length === 0 ? (
          <p className="text-sm text-fg-muted">{t.pro.stock.noMatch}</p>
        ) : (
          <ul className="flex flex-col divide-y divide-line">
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
                      <Trash2 size={18} aria-hidden="true" className="text-fg-muted" />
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
