import { CircleCheck, FileUp, Search, TriangleAlert } from 'lucide-react'
import { useCallback, useEffect, useId, useMemo, useRef, useState, type ChangeEvent } from 'react'
import { Alert, Button } from '../../components/Form'
import { DateText, Num } from '../../components/Numbers'
import { Template } from '../../components/Template'
import {
  BGTE_CHUNK,
  bgteFinishSync,
  bgteMatch,
  bgteStartSync,
  bgteSyncChunk,
  getBgteLayout,
  getBgteLog,
  getBgteSummary,
  saveBgteLayout,
  searchMedicines,
  type BgteChange,
  type BgteLogEntry,
  type BgteMatch,
  type BgteSummary,
  type BgteSyncRow,
  type FoundMedicine,
} from '../../data'
import { useDebounced } from '../../hooks/useDebounced'
import { useI18n } from '../../i18n/context'
import { proErrorMessage } from '../errors'
import { extractTables } from '../import/extract'
import { ImportFileError, type Table } from '../import/types'
import { parseBgteTable } from './parse'
import { REQUIRED_ROLES, type BgteColumns, type BgteRole, type BgteRow, type ParsedFile } from './types'

const MAX_BGTE_ROWS = 20000
const SHOWN = 40
const ROLE_LABEL: BgteRole[] = ['name', 'stock', 'code', 'pump', 'price', 'ref', 'family']

type Decision = { kind: 'link'; medicineId: string; label: string; confirmed: boolean } | { kind: 'ignore' }
type Item = { row: BgteRow; match: BgteMatch; decision?: Decision }

type Totals = {
  created: number
  changed: number
  unchanged: number
  skipped: number
  duplicate: number
  off_rule: number
  above_rule: number
  rule_priced: number
}
const ZERO: Totals = {
  created: 0,
  changed: 0,
  unchanged: 0,
  skipped: 0,
  duplicate: 0,
  off_rule: 0,
  above_rule: 0,
  rule_priced: 0,
}

type Step =
  | { kind: 'file' }
  | { kind: 'columns'; table: Table; fileName: string }
  | { kind: 'matching'; done: number; total: number }
  | { kind: 'review' }
  | { kind: 'preview'; done: number; total: number }
  | { kind: 'summary' }
  | { kind: 'apply'; done: number; total: number }
  | { kind: 'done'; totals: Totals; zeroed: number }

const isAuto = (m: BgteMatch) => m.status === 'linked' || m.status === 'barcode' || m.status === 'cip' || m.status === 'name'

function Bar({ done, total }: { done: number; total: number }) {
  const percent = total > 0 ? Math.min(100, Math.round((done / total) * 100)) : 0
  return (
    <div
      role="progressbar"
      aria-valuemin={0}
      aria-valuemax={100}
      aria-valuenow={percent}
      className="h-3 w-full overflow-hidden rounded-full bg-mist"
    >
      <div className="h-full bg-teal transition-[width]" style={{ width: `${percent}%` }} />
    </div>
  )
}

function Count({ label, value, tone = 'bg-mist' }: { label: string; value: number; tone?: string }) {
  return (
    <div className={`flex flex-1 flex-col gap-1 rounded-control p-3 ${tone}`}>
      <dt className="text-sm">{label}</dt>
      <dd className="text-2xl font-extrabold tabular-nums">
        <Num value={value} />
      </dd>
    </div>
  )
}

/** Searches the national registry (any pharmacy, any role) and gives back the chosen medicine. */
function ReferencePicker({ onPick, onCancel }: { onPick: (m: FoundMedicine) => void; onCancel: () => void }) {
  const { t } = useI18n()
  const tb = t.bgte
  const [query, setQuery] = useState('')
  const [found, setFound] = useState<FoundMedicine[]>([])
  const [busy, setBusy] = useState(false)
  const debounced = useDebounced(query, 250)
  useEffect(() => {
    if (debounced.trim().length < 2) {
      setFound([])
      return
    }
    let live = true
    setBusy(true)
    searchMedicines(debounced.trim(), 8)
      .then((r) => live && setFound(r))
      .catch(() => live && setFound([]))
      .finally(() => live && setBusy(false))
    return () => {
      live = false
    }
  }, [debounced])
  return (
    <div className="mt-2 flex flex-col gap-2 rounded-control border border-edge bg-white p-2">
      <div className="flex items-center gap-2">
        <Search size={18} aria-hidden className="text-slate" />
        <input
          autoFocus
          value={query}
          onChange={(e) => setQuery(e.target.value)}
          placeholder={tb.searchPlaceholder}
          aria-label={tb.searchPlaceholder}
          className="h-10 min-w-0 flex-1 rounded-control border border-edge px-3"
        />
        <button type="button" onClick={onCancel} className="h-10 rounded-control px-3 text-sm text-slate hover:bg-mist">
          {tb.cancel}
        </button>
      </div>
      {busy && <p className="text-sm text-slate">{tb.searching}</p>}
      <ul className="flex flex-col">
        {found.map((m) => (
          <li key={m.id}>
            <button
              type="button"
              onClick={() => onPick(m)}
              className="flex w-full flex-col items-start rounded-control px-3 py-2 text-start hover:bg-mist"
            >
              <bdi className="font-medium">{m.name}</bdi>
              <bdi className="text-sm text-slate">{[m.form, m.dci].filter(Boolean).join(' · ')}</bdi>
            </button>
          </li>
        ))}
      </ul>
    </div>
  )
}

/** One item the user has to decide on. */
function ReviewCard({ item, onDecide }: { item: Item; onDecide: (d: Decision | undefined) => void }) {
  const { t } = useI18n()
  const tb = t.bgte
  const [picking, setPicking] = useState(false)
  const top = item.match.candidates[0]
  const d = item.decision
  return (
    <li className="rounded-control border border-edge bg-white p-3">
      <div className="flex flex-wrap items-start justify-between gap-2">
        <div className="min-w-0">
          <bdi className="block font-medium">{item.row.name}</bdi>
          <p className="text-sm text-slate">
            <bdi dir="ltr">{item.row.code || '—'}</bdi> · {tb.stock} <Num value={item.row.stock ?? 0} />
            {item.row.price != null && (
              <>
                {' '}
                · {tb.price} <Num value={item.row.price} />
              </>
            )}
          </p>
        </div>
        {d && (
          <button type="button" onClick={() => onDecide(undefined)} className="text-sm text-teal-dark underline">
            {tb.undo}
          </button>
        )}
      </div>
      {d?.kind === 'link' && (
        <p className="mt-2 flex items-center gap-1 text-sm font-medium text-teal-dark">
          <CircleCheck size={16} aria-hidden /> <bdi>{d.label}</bdi>
        </p>
      )}
      {d?.kind === 'ignore' && <p className="mt-2 text-sm text-slate">{tb.willIgnore}</p>}
      {!d && (
        <>
          {top && (
            <p className="mt-2 text-sm">
              {tb.suggested}: <bdi className="font-medium">{top.name}</bdi>{' '}
              <bdi className="text-slate">{[top.form, top.dci].filter(Boolean).join(' · ')}</bdi>
            </p>
          )}
          <div className="mt-2 flex flex-wrap gap-2">
            {top && (
              <Button
                type="button"
                className="!h-9"
                onClick={() =>
                  onDecide({
                    kind: 'link',
                    medicineId: top.id,
                    label: top.name,
                    confirmed: true,
                  })
                }
              >
                {tb.accept}
              </Button>
            )}
            <Button type="button" variant="secondary" className="!h-9" onClick={() => setPicking(true)}>
              {tb.choose}
            </Button>
            <Button type="button" variant="secondary" className="!h-9" onClick={() => onDecide({ kind: 'ignore' })}>
              {tb.ignore}
            </Button>
          </div>
          {picking && (
            <ReferencePicker
              onCancel={() => setPicking(false)}
              onPick={(m) => {
                setPicking(false)
                onDecide({
                  kind: 'link',
                  medicineId: m.id,
                  label: m.name,
                  confirmed: true,
                })
              }}
            />
          )}
        </>
      )}
    </li>
  )
}

/** The columns are not recognised: the user says which is which, once. */
function ColumnsPicker({ table, onDone, onBack }: { table: Table; onDone: (columns: BgteColumns) => void; onBack: () => void }) {
  const { t } = useI18n()
  const tb = t.bgte
  const id = useId()
  const width = Math.max(...table.rows.slice(0, 80).map((r) => r.length), 0)
  const start = Math.max(
    0,
    table.rows.findIndex((r) => r.filter((c) => c.trim() !== '').length >= 4),
  )
  const samples = table.rows.slice(start, start + 4)
  const [columns, setColumns] = useState<BgteColumns>({})
  const ok = REQUIRED_ROLES.every((r) => columns[r] !== undefined)
  const sampleOf = (c: number) =>
    samples
      .map((r) => (r[c] ?? '').trim())
      .filter(Boolean)
      .slice(0, 2)
      .join(' | ')
      .slice(0, 40)
  const used = new Set(Object.values(columns))
  const candidates = Array.from({ length: width }, (_, c) => c).filter((c) => samples.some((r) => (r[c] ?? '').trim() !== ''))
  return (
    <div className="flex flex-col gap-3">
      <h2 className="text-lg font-bold">{tb.columnsTitle}</h2>
      <p className="text-sm text-slate">{tb.columnsHint}</p>
      {ROLE_LABEL.map((role) => (
        <div key={role} className="flex flex-col gap-1">
          <label htmlFor={`${id}-${role}`} className="text-sm font-medium">
            {tb.roles[role]} {REQUIRED_ROLES.includes(role) && <span className="text-danger">*</span>}
          </label>
          <select
            id={`${id}-${role}`}
            value={columns[role] ?? ''}
            onChange={(e) =>
              setColumns((prev) => ({
                ...prev,
                [role]: e.target.value === '' ? undefined : Number(e.target.value),
              }))
            }
            className="h-11 rounded-control border border-edge bg-white px-3"
          >
            <option value="">{tb.notPresent}</option>
            {candidates.map((c) => (
              <option key={c} value={c} disabled={used.has(c) && columns[role] !== c}>
                {tb.columnN.replace('{n}', String(c + 1))} — {sampleOf(c)}
              </option>
            ))}
          </select>
        </div>
      ))}
      <div className="flex gap-2">
        <Button type="button" disabled={!ok} onClick={() => onDone(columns)}>
          {tb.continue}
        </Button>
        <Button type="button" variant="secondary" onClick={onBack}>
          {tb.back}
        </Button>
      </div>
    </div>
  )
}

/**
 * BGTE stock synchronisation (046): file → rows → matching (saved links, barcode dictionary, CIP7, name) → the few
 * the user decides → preview → apply. The file itself never leaves the browser; only resolved lines are sent, in chunks.
 */
export function BgteSync({ pharmacyId, pharmacyName, onBehalf = false }: { pharmacyId: string; pharmacyName: string; onBehalf?: boolean }) {
  const { t } = useI18n()
  const tb = t.bgte
  const fileInput = useRef<HTMLInputElement>(null)
  const [step, setStep] = useState<Step>({ kind: 'file' })
  const [summary, setSummary] = useState<BgteSummary | null>(null)
  const [log, setLog] = useState<BgteLogEntry[]>([])
  const [onlyInStock, setOnlyInStock] = useState(true)
  const [error, setError] = useState<string | null>(null)
  const [fileName, setFileName] = useState('')
  const [parsed, setParsed] = useState<ParsedFile | null>(null)
  const [items, setItems] = useState<Item[]>([])
  const [shown, setShown] = useState(SHOWN)
  const [totals, setTotals] = useState<Totals>(ZERO)
  const [changes, setChanges] = useState<BgteChange[]>([])
  const [finish, setFinish] = useState<{
    missing: number
    linked: number
    tooMany: boolean
  }>({ missing: 0, linked: 0, tooMany: false })
  const [confirmMany, setConfirmMany] = useState(false)

  const reload = useCallback(async () => {
    try {
      const [s, l] = await Promise.all([getBgteSummary(pharmacyId), getBgteLog(pharmacyId, 5)])
      setSummary(s)
      setLog(l)
      setOnlyInStock(s.syncs === 0)
    } catch (e) {
      setError(proErrorMessage(e, t))
    }
  }, [pharmacyId, t])
  useEffect(() => {
    void reload()
  }, [reload])

  const fail = (e: unknown) => {
    setError(proErrorMessage(e, t))
    setStep((s) =>
      s.kind === 'matching' || s.kind === 'preview' || s.kind === 'apply' ? { kind: s.kind === 'matching' ? 'file' : 'review' } : s,
    )
  }

  /** Rows → matching → review. */
  const run = useCallback(
    async (file: ParsedFile, name: string) => {
      setParsed(file)
      setFileName(name)
      setError(null)
      const rows = file.rows
      setStep({ kind: 'matching', done: 0, total: rows.length })
      try {
        const matches = await bgteMatch(
          pharmacyId,
          rows.map((r, i) => ({
            i: i + 1,
            key: r.key,
            barcode: r.barcode || null,
            cip13: r.cip13,
            name: r.name,
            link_only: onlyInStock && (r.stock ?? 0) === 0,
          })),
          (done) => setStep({ kind: 'matching', done, total: rows.length }),
        )
        const byIndex = new Map(matches.map((m) => [m.i, m]))
        setItems(
          rows.map((row, i) => ({
            row,
            match: byIndex.get(i + 1) ?? {
              i: i + 1,
              status: 'none',
              medicine_id: null,
              candidates: [],
            },
          })),
        )
        setShown(SHOWN)
        setStep({ kind: 'review' })
      } catch (e) {
        fail(e)
      }
    },
    // eslint-disable-next-line react-hooks/exhaustive-deps
    [pharmacyId, onlyInStock],
  )

  async function onFile(e: ChangeEvent<HTMLInputElement>) {
    const chosen = e.target.files?.[0]
    e.target.value = ''
    if (!chosen) return
    setError(null)
    try {
      const tables = await extractTables(chosen, MAX_BGTE_ROWS)
      let saved: BgteColumns | undefined
      try {
        saved = ((await getBgteLayout(pharmacyId)) as BgteColumns | null) ?? undefined
      } catch {
        saved = undefined
      }
      // First the automatic reading, then the columns saved for this pharmacy.
      for (const table of tables) {
        const auto = parseBgteTable(table)
        if (auto && auto.rows.length > 0) return void (await run(auto, chosen.name))
      }
      for (const table of tables) {
        const manual = saved ? parseBgteTable(table, saved) : null
        if (manual && manual.rows.length > 0) return void (await run(manual, chosen.name))
      }
      setFileName(chosen.name)
      setStep({ kind: 'columns', table: tables[0], fileName: chosen.name })
    } catch (err) {
      if (err instanceof ImportFileError)
        setError(err.code === 'oldFormat' ? tb.oldXls : t.pro.import.fileErrors[err.code].replace('{max}', String(MAX_BGTE_ROWS)))
      else setError(proErrorMessage(err, t))
    }
  }

  async function onColumns(table: Table, name: string, columns: BgteColumns) {
    const file = parseBgteTable(table, columns)
    if (!file || file.rows.length === 0) {
      setError(tb.noRows)
      return
    }
    try {
      await saveBgteLayout(pharmacyId, columns as Record<string, number>)
    } catch {
      // The mapping is only a convenience: the upload goes on.
    }
    await run(file, name)
  }

  // ------------------------------------------------------------ what is asked, what is sent
  const view = useMemo(() => {
    const ask: number[] = []
    let auto = 0
    let remembered = 0
    let outOfScope = 0
    let invalid = 0
    items.forEach((it, i) => {
      if (it.match.status === 'ignored') remembered++
      else if (it.row.stock === null) invalid++
      else if (isAuto(it.match)) auto++
      else if (onlyInStock && it.row.stock === 0) outOfScope++
      else ask.push(i)
    })
    const decided = ask.filter((i) => items[i].decision).length
    return { ask, auto, remembered, outOfScope, invalid, decided }
  }, [items, onlyInStock])

  const toSyncRows = useCallback((): BgteSyncRow[] => {
    const out: BgteSyncRow[] = []
    for (const it of items) {
      const { row, match, decision } = it
      if (match.status === 'ignored' || row.stock === null) continue
      const common = { key: row.key, label: row.name.slice(0, 200) }
      if (isAuto(match) && match.medicine_id) {
        out.push({
          ...common,
          medicine_id: match.medicine_id,
          stock: row.stock,
          pump: row.pump,
          price: row.price,
          barcode: row.barcode || null,
        })
      } else if (decision?.kind === 'link') {
        out.push({
          ...common,
          medicine_id: decision.medicineId,
          stock: row.stock,
          pump: row.pump,
          price: row.price,
          barcode: row.barcode || null,
          user_confirmed: decision.confirmed,
        })
      } else if (decision?.kind === 'ignore') {
        out.push({ ...common, ignore: true })
      }
    }
    return out
  }, [items])

  const setDecision = (index: number, decision: Decision | undefined) =>
    setItems((prev) => prev.map((it, i) => (i === index ? { ...it, decision } : it)))

  const acceptStrong = () =>
    setItems((prev) =>
      prev.map((it) => {
        const top = it.match.candidates[0]
        if (it.decision || isAuto(it.match) || it.match.status === 'ignored' || !top?.strong || top.score < 0.7) return it
        if (onlyInStock && it.row.stock === 0) return it
        return {
          ...it,
          decision: {
            kind: 'link',
            medicineId: top.id,
            label: top.name,
            confirmed: true,
          },
        }
      }),
    )
  const ignoreRest = () =>
    setItems((prev) =>
      prev.map((it) =>
        it.decision || isAuto(it.match) || it.match.status === 'ignored' || it.row.stock === null || (onlyInStock && it.row.stock === 0)
          ? it
          : { ...it, decision: { kind: 'ignore' } },
      ),
    )

  // ------------------------------------------------------------ preview / apply
  async function send(preview: boolean, onProgress: (done: number, total: number) => void) {
    const rows = toSyncRows()
    const start = await bgteStartSync(pharmacyId, fileName, onlyInStock, preview)
    const sum = { ...ZERO }
    const all: BgteChange[] = []
    onProgress(0, rows.length)
    for (let i = 0; i < rows.length; i += BGTE_CHUNK) {
      const part = rows.slice(i, i + BGTE_CHUNK)
      const r = await bgteSyncChunk(start.sync_id, part)
      for (const k of Object.keys(ZERO) as (keyof Totals)[]) sum[k] += r[k]
      if (all.length < 300) all.push(...r.changes)
      onProgress(Math.min(i + BGTE_CHUNK, rows.length), rows.length)
    }
    return { start, sum, all }
  }

  async function startPreview() {
    setError(null)
    setConfirmMany(false)
    setStep({ kind: 'preview', done: 0, total: 1 })
    try {
      const { start, sum, all } = await send(true, (done, total) => setStep({ kind: 'preview', done, total }))
      const end = await bgteFinishSync(start.sync_id)
      setTotals(sum)
      setChanges(all)
      setFinish({
        missing: end.missing ?? 0,
        linked: end.linked_in_stock ?? 0,
        tooMany: Boolean(end.too_many),
      })
      setStep({ kind: 'summary' })
    } catch (e) {
      fail(e)
    }
  }

  async function startApply() {
    setError(null)
    setStep({ kind: 'apply', done: 0, total: 1 })
    try {
      const { start, sum } = await send(false, (done, total) => setStep({ kind: 'apply', done, total }))
      const end = await bgteFinishSync(start.sync_id, confirmMany)
      setStep({ kind: 'done', totals: sum, zeroed: end.zeroed ?? 0 })
      void reload()
    } catch (e) {
      fail(e)
      setStep({ kind: 'summary' })
    }
  }

  const nameByKey = useMemo(() => new Map(items.map((it) => [it.row.key, it.row.name])), [items])
  const unmatchedCount = view.ask.filter((i) => items[i].decision?.kind !== 'link').length

  // ------------------------------------------------------------ screens
  if (step.kind === 'matching' || step.kind === 'preview' || step.kind === 'apply') {
    const label = step.kind === 'matching' ? tb.matching : step.kind === 'preview' ? tb.previewing : tb.applying
    return (
      <div className="flex flex-col gap-3" aria-live="polite">
        <p>
          <Template
            text={label}
            values={{
              done: <Num value={step.done} />,
              total: <Num value={step.total} />,
            }}
          />
        </p>
        <Bar done={step.done} total={step.total} />
        <p className="text-sm text-slate">{tb.keepOpen}</p>
      </div>
    )
  }

  if (step.kind === 'columns') {
    return (
      <div className="flex flex-col gap-3">
        {error && <Alert kind="error">{error}</Alert>}
        <ColumnsPicker
          table={step.table}
          onDone={(c) => void onColumns(step.table, step.fileName, c)}
          onBack={() => setStep({ kind: 'file' })}
        />
      </div>
    )
  }

  if (step.kind === 'review' && parsed) {
    const visible = view.ask.slice(0, shown)
    return (
      <div className="flex flex-col gap-4">
        {error && <Alert kind="error">{error}</Alert>}
        <p className="text-sm text-slate">
          <Template
            text={tb.readSummary}
            values={{
              rows: <Num value={parsed.rows.length} />,
              ignored: <Num value={parsed.ignored} />,
              dups: <Num value={parsed.duplicates} />,
            }}
          />
        </p>
        <dl className="flex flex-wrap gap-2">
          <Count label={tb.cAuto} value={view.auto} tone="bg-teal-soft" />
          <Count label={tb.cRemembered} value={view.remembered} />
          <Count label={tb.cAsk} value={view.ask.length} tone="bg-warn-soft" />
          {view.outOfScope > 0 && <Count label={tb.cOutOfScope} value={view.outOfScope} />}
        </dl>
        {view.invalid > 0 && (
          <Alert kind="info">
            <Template text={tb.invalidRows} values={{ n: <Num value={view.invalid} /> }} />
          </Alert>
        )}
        {view.ask.length > 0 && (
          <>
            <div>
              <h2 className="text-lg font-bold">{tb.reviewTitle}</h2>
              <p className="text-sm text-slate">{tb.reviewHint}</p>
            </div>
            <div className="flex flex-wrap gap-2">
              <Button type="button" variant="secondary" onClick={acceptStrong}>
                {tb.acceptStrong}
              </Button>
              <Button type="button" variant="secondary" onClick={ignoreRest}>
                {tb.ignoreRest}
              </Button>
            </div>
            <ul className="flex flex-col gap-2">
              {visible.map((i) => (
                <ReviewCard key={items[i].row.key} item={items[i]} onDecide={(d) => setDecision(i, d)} />
              ))}
            </ul>
            {view.ask.length > shown && (
              <Button type="button" variant="secondary" onClick={() => setShown((n) => n + SHOWN)}>
                {tb.showMore} (<Num value={view.ask.length - shown} />)
              </Button>
            )}
            {view.ask.length - view.decided > 0 && (
              <p className="text-sm text-slate">
                <Template text={tb.undecided} values={{ n: <Num value={view.ask.length - view.decided} /> }} />
              </p>
            )}
          </>
        )}
        <div className="flex flex-wrap gap-2">
          <Button type="button" onClick={() => void startPreview()}>
            {tb.toPreview}
          </Button>
          <Button type="button" variant="secondary" onClick={() => setStep({ kind: 'file' })}>
            {tb.back}
          </Button>
        </div>
      </div>
    )
  }

  if (step.kind === 'summary') {
    const blocked = finish.tooMany && !confirmMany
    return (
      <div className="flex flex-col gap-4">
        {error && <Alert kind="error">{error}</Alert>}
        <h2 className="text-lg font-bold">{tb.previewTitle}</h2>
        <dl className="flex flex-wrap gap-2">
          <Count label={tb.cNew} value={totals.created} tone="bg-teal-soft" />
          <Count label={tb.cChanged} value={totals.changed} tone="bg-warn-soft" />
          <Count label={tb.cUnchanged} value={totals.unchanged} />
          <Count label={tb.cUnmatched} value={unmatchedCount} />
          <Count label={tb.cZero} value={finish.missing} tone={finish.tooMany ? 'bg-warn-soft' : 'bg-mist'} />
        </dl>
        <ul className="list-disc ps-5 text-sm text-slate">
          {totals.skipped > 0 && (
            <li>
              <Template text={tb.skippedNote} values={{ n: <Num value={totals.skipped} /> }} />
            </li>
          )}
          {totals.duplicate > 0 && (
            <li>
              <Template text={tb.duplicateNote} values={{ n: <Num value={totals.duplicate} /> }} />
            </li>
          )}
          <li>
            <Template
              text={tb.ruleOff}
              values={{
                n: <Num value={totals.off_rule} />,
                above: <Num value={totals.above_rule} />,
              }}
            />
          </li>
          {totals.rule_priced > 0 && (
            <li>
              <Template text={tb.ruleFilled} values={{ n: <Num value={totals.rule_priced} /> }} />
            </li>
          )}
          <li>{tb.noDate}</li>
        </ul>
        {finish.tooMany && (
          <Alert kind="error">
            <p className="flex items-start gap-1 font-medium">
              <TriangleAlert size={18} aria-hidden className="mt-0.5 shrink-0" />
              <Template
                text={tb.tooMany}
                values={{
                  n: <Num value={finish.missing} />,
                  linked: <Num value={finish.linked} />,
                }}
              />
            </p>
            <label className="mt-2 flex items-center gap-2 text-sm">
              <input type="checkbox" checked={confirmMany} onChange={(e) => setConfirmMany(e.target.checked)} className="size-5" />
              {tb.confirmMany}
            </label>
          </Alert>
        )}
        {changes.length > 0 && (
          <details className="rounded-control border border-edge p-3">
            <summary className="cursor-pointer font-medium">{tb.changesTitle}</summary>
            <ul className="mt-2 flex flex-col gap-1 text-sm">
              {changes.slice(0, 30).map((c) => (
                <li key={c.key} className="flex flex-wrap justify-between gap-2">
                  <bdi>{nameByKey.get(c.key) ?? c.key}</bdi>
                  <span className="tabular-nums">
                    <Num value={c.prev_quantity ?? 0} /> → <Num value={c.new_quantity} />
                  </span>
                </li>
              ))}
            </ul>
          </details>
        )}
        <div className="flex flex-wrap gap-2">
          <Button type="button" disabled={blocked} onClick={() => void startApply()}>
            {tb.apply}
          </Button>
          <Button type="button" variant="secondary" onClick={() => setStep({ kind: 'review' })}>
            {tb.back}
          </Button>
        </div>
      </div>
    )
  }

  if (step.kind === 'done') {
    return (
      <div className="flex flex-col gap-3">
        <Alert kind="success">
          <Template
            text={tb.done}
            values={{
              created: <Num value={step.totals.created} />,
              changed: <Num value={step.totals.changed} />,
              zeroed: <Num value={step.zeroed} />,
            }}
          />
        </Alert>
        <p className="text-sm text-slate">{tb.noDate}</p>
        <div>
          <Button type="button" variant="secondary" onClick={() => setStep({ kind: 'file' })}>
            {tb.another}
          </Button>
        </div>
      </div>
    )
  }

  // step: file
  return (
    <div className="flex flex-col gap-4">
      {onBehalf && (
        <Alert kind="info">
          <Template text={tb.onBehalfBanner} values={{ name: <bdi className="font-bold">{pharmacyName}</bdi> }} />
        </Alert>
      )}
      <p>{tb.intro}</p>
      {summary && (
        <p className="text-sm text-slate">
          {summary.syncs === 0 ? (
            tb.firstTime
          ) : (
            <Template
              text={tb.linksSummary}
              values={{
                links: <Num value={summary.links} />,
                ignored: <Num value={summary.ignored} />,
                date: summary.last_at ? <DateText day={summary.last_at.slice(0, 10)} /> : '—',
              }}
            />
          )}
        </p>
      )}
      {summary && !summary.subscription_active && <Alert kind="error">{t.pro.errors.subscription_inactive}</Alert>}
      <label className="flex items-start gap-2">
        <input type="checkbox" checked={onlyInStock} onChange={(e) => setOnlyInStock(e.target.checked)} className="mt-1 size-5" />
        <span>
          <span className="font-medium">{tb.onlyInStock}</span>
          <span className="block text-sm text-slate">{tb.onlyInStockHint}</span>
        </span>
      </label>
      {error && <Alert kind="error">{error}</Alert>}
      <input
        ref={fileInput}
        type="file"
        accept=".xlsx,.xls,.csv,.txt,.tsv"
        onChange={(e) => void onFile(e)}
        className="sr-only"
        tabIndex={-1}
      />
      <div>
        <Button type="button" onClick={() => fileInput.current?.click()} disabled={summary ? !summary.subscription_active : false}>
          <FileUp size={18} aria-hidden /> {tb.pickFile}
        </Button>
        <p className="mt-1 text-sm text-slate">{tb.formats}</p>
      </div>
      {log.length > 0 && (
        <section>
          <h2 className="mb-2 text-lg font-bold">{tb.logTitle}</h2>
          <ul className="flex flex-col gap-1 text-sm">
            {log.map((l) => (
              <li key={l.id} className="rounded-control border border-edge p-2">
                <DateText day={l.at.slice(0, 10)} /> — <bdi>{l.by ?? '—'}</bdi>{' '}
                {l.on_behalf && <span className="text-slate">({tb.onBehalfShort})</span>}
                <br />
                <Template
                  text={tb.logLine}
                  values={{
                    created: <Num value={l.created} />,
                    changed: <Num value={l.changed} />,
                    zeroed: <Num value={l.zeroed} />,
                  }}
                />
              </li>
            ))}
          </ul>
        </section>
      )}
    </div>
  )
}
