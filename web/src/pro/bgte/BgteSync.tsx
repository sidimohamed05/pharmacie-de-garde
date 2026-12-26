import { Download, FileUp, TriangleAlert } from 'lucide-react'
import { useCallback, useEffect, useId, useRef, useState, type ChangeEvent } from 'react'
import { Link } from 'react-router'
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
  type BgteLogEntry,
  type BgteMatch,
  type BgteSummary,
  type BgteSyncRow,
  DataError,
} from '../../data'
import { useI18n } from '../../i18n/context'
import { proErrorMessage } from '../errors'
import { ACCEPTED_FILES, extractTables } from '../import/extract'
import { buildTemplate, downloadBlob } from '../import/template'
import { ImportFileError, type Table } from '../import/types'
import { parseBgteTable } from './parse'
import { REQUIRED_ROLES, type BgteColumns, type BgteRole, type BgteRow, type ParsedFile } from './types'
import { UndoImport } from './UndoImport'

const MAX_FILE_LINES = 50000
const ROLE_LABEL: BgteRole[] = ['name', 'stock', 'code', 'pump', 'price', 'expiry', 'form', 'dosage', 'ref', 'family']

/** Example lines of the empty template (name, DCI, form, barcode, stock, sale price). */
const TEMPLATE_EXAMPLES: [string, string, string, string, number, number][] = [
  ['Doliprane 500 mg', 'Paracétamol', 'Comprimé', '', 40, 60],
  ['Augmentin 1 g', 'Amoxicilline + acide clavulanique', 'Sachet', '', 12, 350],
]

type Item = { row: BgteRow; match: BgteMatch }

type Totals = {
  created: number
  changed: number
  unchanged: number
  skipped: number
  duplicate: number
  off_rule: number
  above_rule: number
  rule_priced: number
  linked: number
  private: number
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
  linked: 0,
  private: 0,
}

/** An upload being sent: what was already accepted by the server, so that a cut connection resumes where it stopped. */
type Upload = { syncId: string | null; rows: BgteSyncRow[]; next: number; sum: Totals }

type Step =
  | { kind: 'file' }
  | { kind: 'columns'; table: Table; fileName: string }
  | { kind: 'matching'; done: number; total: number }
  | { kind: 'preview'; done: number; total: number }
  | { kind: 'summary' }
  | { kind: 'apply'; done: number; total: number }
  | { kind: 'stopped'; done: number; total: number }
  | { kind: 'done'; totals: Totals; zeroed: number }

/** Matched with confidence: the saved link, the barcode, the CIP7, the automatic name. Everything else becomes a pharmacy product. */
const isAuto = (m: BgteMatch) => m.status === 'linked' || m.status === 'barcode' || m.status === 'cip' || m.status === 'name'

/** The rows sent to the server: matched ones with their medicine, the others WITHOUT (a pharmacy product). Nobody is asked. */
function buildRows(items: Item[], onlyInStock: boolean): BgteSyncRow[] {
  const out: BgteSyncRow[] = []
  for (const { row, match } of items) {
    if (match.status === 'ignored' || row.stock === null) continue
    const common = {
      key: row.key,
      label: row.name.slice(0, 200),
      stock: row.stock,
      pump: row.pump,
      price: row.price,
      barcodes: row.barcodes,
      batches: row.batches,
      old_keys: row.oldKeys,
    }
    if (isAuto(match) && match.medicine_id) {
      out.push({ ...common, medicine_id: match.medicine_id })
    } else if (!(onlyInStock && row.stock === 0)) {
      out.push({ ...common, name: row.name.slice(0, 200) })
    }
  }
  return out
}

const wait = (ms: number) => new Promise((resolve) => setTimeout(resolve, ms))

/** A call that failed because of the connection is tried again, a little later each time. */
async function retrying<T>(call: () => Promise<T>): Promise<T> {
  for (let attempt = 1; ; attempt++) {
    try {
      return await call()
    } catch (e) {
      if (!(e instanceof DataError && e.code === 'network') || attempt >= 4) throw e
      await wait(attempt * 2000)
    }
  }
}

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
 * THE stock importer (046, 049), for every file: BGTE export, any Excel or CSV, a Word table. File → rows (columns found by
 * their names, else mapped once by hand) → matching (saved links, barcode dictionary, CIP7, name) → preview (counts only) →
 * one button. Nobody is ever asked about an item: what is matched with confidence is tied to the registry, everything else
 * becomes a pharmacy product (with its name, codes, prices, quantity and dates).
 * The file itself never leaves the browser; only the lines are sent, in chunks that can be resumed.
 */
export function BgteSync({ pharmacyId, pharmacyName, onBehalf = false }: { pharmacyId: string; pharmacyName: string; onBehalf?: boolean }) {
  const { t, dir } = useI18n()
  const tb = t.bgte
  const fileInput = useRef<HTMLInputElement>(null)
  const [step, setStep] = useState<Step>({ kind: 'file' })
  const [summary, setSummary] = useState<BgteSummary | null>(null)
  const [log, setLog] = useState<BgteLogEntry[]>([])
  const [onlyInStock, setOnlyInStock] = useState(false)
  const [zeroMissing, setZeroMissing] = useState(false)
  const upload = useRef<Upload | null>(null)
  const [templateBusy, setTemplateBusy] = useState(false)
  const [error, setError] = useState<string | null>(null)
  const [fileName, setFileName] = useState('')
  const [parsed, setParsed] = useState<ParsedFile | null>(null)
  const [items, setItems] = useState<Item[]>([])
  const [totals, setTotals] = useState<Totals>(ZERO)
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
    } catch (e) {
      setError(proErrorMessage(e, t))
    }
  }, [pharmacyId, t])
  useEffect(() => {
    void reload()
  }, [reload])

  const fail = (e: unknown) => {
    setError(proErrorMessage(e, t))
    setStep({ kind: 'file' })
  }

  /** Rows → matching → preview (automatic: counts only). */
  const run = useCallback(
    async (file: ParsedFile, name: string) => {
      setParsed(file)
      setZeroMissing(file.isBgte)
      setFileName(name)
      setError(null)
      const rows = file.rows
      upload.current = null
      setStep({ kind: 'matching', done: 0, total: rows.length })
      try {
        const matches = await bgteMatch(
          pharmacyId,
          rows.map((r, i) => ({
            i: i + 1,
            key: r.key,
            barcode: r.barcode || null,
            cip13: [...new Set([...r.cip13, ...r.barcodes.filter((b) => b !== r.barcode && b.length > 7)])],
            // A nameless line is never matched by its « صنف بلا اسم » label: only by its links and barcodes.
            name: r.needsName ? '' : r.name,
            needs_name: r.needsName,
            old_keys: r.oldKeys,
            link_only: onlyInStock && (r.stock ?? 0) === 0,
          })),
          (done) => setStep({ kind: 'matching', done, total: rows.length }),
        )
        const byIndex = new Map(matches.map((m) => [m.i, m]))
        const matched: Item[] = rows.map((row, i) => ({
          row,
          match: byIndex.get(i + 1) ?? { i: i + 1, status: 'none', medicine_id: null, candidates: [] },
        }))
        setItems(matched)
        await preview(matched, name)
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
      const tables = await extractTables(chosen, MAX_FILE_LINES)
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
        setError(err.code === 'oldFormat' ? tb.oldXls : t.pro.import.fileErrors[err.code].replace('{max}', String(MAX_FILE_LINES)))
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

  // ------------------------------------------------------------ preview / apply
  /** Sends what is left of an upload; `job` keeps the place, so calling it again resumes. */
  async function send(job: Upload, name: string, dry: boolean, onProgress: (done: number, total: number) => void) {
    job.syncId ??= (await retrying(() => bgteStartSync(pharmacyId, name, onlyInStock, dry))).sync_id
    const syncId = job.syncId
    const total = job.rows.length
    onProgress(Math.min(job.next, total), total)
    while (job.next < total) {
      const from = job.next
      const r = await retrying(() => bgteSyncChunk(syncId, job.rows.slice(from, from + BGTE_CHUNK), from / BGTE_CHUNK))
      for (const k of Object.keys(ZERO) as (keyof Totals)[]) job.sum[k] += r[k]
      job.next = from + BGTE_CHUNK
      onProgress(Math.min(job.next, total), total)
    }
    return syncId
  }

  async function preview(list: Item[], name: string) {
    setConfirmMany(false)
    const job: Upload = { syncId: null, rows: buildRows(list, onlyInStock), next: 0, sum: { ...ZERO } }
    setStep({ kind: 'preview', done: 0, total: job.rows.length })
    const syncId = await send(job, name, true, (done, total) => setStep({ kind: 'preview', done, total }))
    const end = await retrying(() => bgteFinishSync(syncId))
    setTotals(job.sum)
    setFinish({ missing: end.missing ?? 0, linked: end.linked_in_stock ?? 0, tooMany: Boolean(end.too_many) })
    setStep({ kind: 'summary' })
  }

  /** « Approve all », and « resume » after a cut: the same job goes on from its first unaccepted chunk. */
  async function apply() {
    setError(null)
    const job = (upload.current ??= { syncId: null, rows: buildRows(items, onlyInStock), next: 0, sum: { ...ZERO } })
    const total = job.rows.length
    setStep({ kind: 'apply', done: Math.min(job.next, total), total })
    try {
      const syncId = await send(job, fileName, false, (done) => setStep({ kind: 'apply', done, total }))
      let zeroed = 0
      try {
        zeroed = (await retrying(() => bgteFinishSync(syncId, confirmMany, zeroMissing))).zeroed ?? 0
      } catch (e) {
        // The answer of a first « finish » was lost: the upload is already closed, so it is done.
        if (!(e instanceof DataError && e.message === 'sync_closed')) throw e
      }
      upload.current = null
      setStep({ kind: 'done', totals: job.sum, zeroed })
      void reload()
    } catch (e) {
      setError(proErrorMessage(e, t))
      setStep({ kind: 'stopped', done: Math.min(job.next, total), total })
    }
  }

  async function downloadTemplate() {
    setTemplateBusy(true)
    try {
      const blob = await buildTemplate({
        sheetName: t.pro.import.sheetName,
        headers: t.pro.import.headers,
        examples: TEMPLATE_EXAMPLES,
        rightToLeft: dir === 'rtl',
      })
      downloadBlob(blob, 'dawai-stock.xlsx')
    } catch (e) {
      setError(proErrorMessage(e, t))
    } finally {
      setTemplateBusy(false)
    }
  }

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

  if (step.kind === 'stopped') {
    return (
      <div className="flex flex-col gap-3">
        {error && <Alert kind="error">{error}</Alert>}
        <p>
          <Template text={tb.stopped} values={{ done: <Num value={step.done} />, total: <Num value={step.total} /> }} />
        </p>
        <Bar done={step.done} total={step.total} />
        <div className="flex flex-wrap gap-2">
          <Button type="button" onClick={() => void apply()}>
            {tb.resume}
          </Button>
          <Button type="button" variant="secondary" onClick={() => setStep({ kind: 'file' })}>
            {tb.abandon}
          </Button>
        </div>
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

  if (step.kind === 'summary' && parsed) {
    const blocked = zeroMissing && finish.tooMany && !confirmMany
    const rows = parsed.rows
    const count = (test: (r: BgteRow) => boolean) => rows.filter(test).length
    // Nameless lines that no barcode named.
    const unnamed = items.filter((i) => i.row.needsName && !(isAuto(i.match) && i.match.medicine_id)).length
    return (
      <div className="flex flex-col gap-4">
        {error && <Alert kind="error">{error}</Alert>}
        <h2 className="text-lg font-bold">{tb.previewTitle}</h2>
        <h3 className="font-bold">{tb.fileTitle}</h3>
        <dl className="grid grid-cols-2 gap-2 sm:grid-cols-3">
          <Count label={tb.cItems} value={rows.length} tone="bg-teal-soft" />
          <Count label={tb.cInStock} value={count((r) => (r.stock ?? 0) > 0)} />
          <Count label={tb.cPump} value={count((r) => r.pump !== null)} />
          <Count label={tb.cPrice} value={count((r) => r.price !== null)} />
          <Count label={tb.cDated} value={count((r) => r.hasDate)} />
        </dl>
        <h3 className="font-bold">{tb.cleanTitle}</h3>
        <dl className="grid grid-cols-2 gap-2 sm:grid-cols-3">
          <Count label={tb.cDamaged} value={parsed.damaged} />
          <Count label={tb.cMerged} value={parsed.merged} />
          <Count label={tb.cNegative} value={parsed.negative} />
          <Count label={tb.cBroken} value={parsed.brokenCodes} />
          {parsed.badDates > 0 && <Count label={tb.cBadDates} value={parsed.badDates} tone="bg-warn-soft" />}
          {count((r) => r.stock === null) > 0 && <Count label={tb.cNoStock} value={count((r) => r.stock === null)} tone="bg-warn-soft" />}
        </dl>
        {(parsed.swapped > 0 || unnamed > 0) && (
          <ul className="list-disc ps-5 text-sm">
            {parsed.swapped > 0 && (
              <li>
                <Template text={tb.swappedNote} values={{ n: <Num value={parsed.swapped} /> }} />
              </li>
            )}
            {unnamed > 0 && (
              <li>
                <Template text={tb.unnamedNote} values={{ n: <Num value={unnamed} /> }} />
              </li>
            )}
          </ul>
        )}
        <h3 className="font-bold">{tb.stockTitle}</h3>
        <dl className="grid grid-cols-2 gap-2 sm:grid-cols-3">
          <Count label={tb.cLinked} value={totals.linked} tone="bg-teal-soft" />
          <Count label={tb.cPrivate} value={totals.private} />
          <Count label={tb.cChanged} value={totals.created + totals.changed} tone="bg-warn-soft" />
          <Count label={tb.cUnchanged} value={totals.unchanged} />
          {zeroMissing && <Count label={tb.cZero} value={finish.missing} tone={finish.tooMany ? 'bg-warn-soft' : 'bg-mist'} />}
        </dl>
        <ul className="list-disc ps-5 text-sm text-slate">
          <li>{tb.privateNote}</li>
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
          {totals.off_rule > 0 && (
            <li>
              <Template text={tb.ruleOff} values={{ n: <Num value={totals.off_rule} />, above: <Num value={totals.above_rule} /> }} />
            </li>
          )}
          {totals.rule_priced > 0 && (
            <li>
              <Template text={tb.ruleFilled} values={{ n: <Num value={totals.rule_priced} /> }} />
            </li>
          )}
          <li>{tb.noDate}</li>
        </ul>
        <label className="flex items-start gap-2">
          <input type="checkbox" checked={zeroMissing} onChange={(e) => setZeroMissing(e.target.checked)} className="mt-1 size-5" />
          <span>
            <span className="font-medium">{tb.zeroMissing}</span>
            <span className="block text-sm text-slate">{tb.zeroMissingHint}</span>
          </span>
        </label>
        {zeroMissing && finish.tooMany && (
          <Alert kind="error">
            <p className="flex items-start gap-1 font-medium">
              <TriangleAlert size={18} aria-hidden className="mt-0.5 shrink-0" />
              <Template text={tb.tooMany} values={{ n: <Num value={finish.missing} />, linked: <Num value={finish.linked} /> }} />
            </p>
            <label className="mt-2 flex items-center gap-2 text-sm">
              <input type="checkbox" checked={confirmMany} onChange={(e) => setConfirmMany(e.target.checked)} className="size-5" />
              {tb.confirmMany}
            </label>
          </Alert>
        )}
        <div className="flex flex-wrap gap-2">
          <Button type="button" disabled={blocked} onClick={() => void apply()}>
            {tb.apply}
          </Button>
          <Button type="button" variant="secondary" onClick={() => setStep({ kind: 'file' })}>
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
              linked: <Num value={step.totals.linked} />,
              private: <Num value={step.totals.private} />,
              zeroed: <Num value={step.zeroed} />,
            }}
          />
        </Alert>
        <p className="text-sm text-slate">{tb.privateNote}</p>
        <p className="text-sm text-slate">{tb.noDate}</p>
        <div className="flex flex-wrap gap-2">
          {!onBehalf && (
            <Link to="/pro/stock" className="inline-flex h-11 items-center rounded-control bg-navy px-4 font-medium text-white hover:bg-navy/90">
              {tb.toStock}
            </Link>
          )}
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
        accept={`${ACCEPTED_FILES},.xls`}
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
      <div className="flex flex-wrap items-center gap-3 text-sm text-slate">
        {t.pro.import.templateHint}
        <Button type="button" variant="secondary" loading={templateBusy} onClick={() => void downloadTemplate()}>
          <Download size={18} aria-hidden />
          {t.pro.import.downloadTemplate}
        </Button>
      </div>
      {!onBehalf && <UndoImport pharmacyId={pharmacyId} onUndone={() => void reload()} />}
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
                    linked: <Num value={l.linked} />,
                    private: <Num value={l.private} />,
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
