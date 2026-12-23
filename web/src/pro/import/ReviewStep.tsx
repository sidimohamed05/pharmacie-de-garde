import { CheckCheck, CircleCheck, CircleHelp, CircleX, Plus, SkipForward, TriangleAlert, type LucideIcon } from 'lucide-react'
import { useMemo, useState } from 'react'
import { Button } from '../../components/Form'
import { Num } from '../../components/Numbers'
import { Plural, Template } from '../../components/Template'
import type { CatalogMedicine } from '../../data'
import { useI18n } from '../../i18n/context'
import { MedicineSuggestBox } from '../MedicineSuggestBox'
import { rowError, rowState, type Decision, type ReviewRow, type RowState } from './review'
import { parseQuantity } from './text'

const PAGE = 60
const STATES: RowState[] = ['suggested', 'error', 'new', 'confirmed', 'skipped']
const LOOK: Record<RowState, { icon: LucideIcon; className: string }> = {
  suggested: { icon: CircleHelp, className: 'text-warn-ink' },
  confirmed: { icon: CircleCheck, className: 'text-teal-dark' },
  new: { icon: Plus, className: 'text-navy' },
  skipped: { icon: SkipForward, className: 'text-slate' },
  error: { icon: CircleX, className: 'text-danger' },
}

const chipClass = (active: boolean) =>
  `inline-flex h-11 items-center gap-2 rounded-control border px-3 text-sm font-medium ${
    active ? 'border-teal bg-teal-soft text-navy' : 'border-edge bg-white text-slate hover:border-teal'
  }`
const choiceClass = (active: boolean) =>
  `flex min-h-11 items-center gap-2 rounded-control border px-3 py-2 text-start text-sm ${
    active ? 'border-teal bg-teal-soft font-semibold' : 'border-edge bg-white hover:border-teal hover:bg-teal-soft'
  }`

function MedicineLabel({ medicine }: { medicine: { name: string; form: string | null; holder?: string | null } }) {
  return (
    <bdi dir="ltr">
      <span className="font-semibold">{medicine.name}</span>
      {medicine.form && <span className="font-normal"> · {medicine.form}</span>}
      {medicine.holder && <span className="font-normal text-slate"> · {medicine.holder}</span>}
    </bdi>
  )
}

/** Candidates, catalog search, "new medicine" and "skip". */
function Chooser({
  row,
  catalog,
  pharmacyId,
  stockIds,
  onDecide,
}: {
  row: ReviewRow
  catalog: CatalogMedicine[]
  pharmacyId: string
  stockIds: ReadonlySet<string>
  onDecide: (d: Decision) => void
}) {
  const { t } = useI18n()
  const tr = t.pro.import.review
  const [query, setQuery] = useState('')
  const current = row.decision?.kind === 'medicine' ? row.decision.medicine.id : null
  const typing = query.trim().length >= 2
  return (
    <div role="group" aria-label={tr.which} className="flex flex-col gap-2">
      <p className="text-sm font-medium">{tr.which}</p>
      {!typing && (
        <div className="flex flex-col gap-2 sm:flex-row sm:flex-wrap">
          {row.match.candidates.map((m) => (
            <button key={m.id} type="button" aria-pressed={m.id === current} className={choiceClass(m.id === current)} onClick={() => onDecide({ kind: 'medicine', medicine: m })}>
              <CircleCheck size={16} aria-hidden="true" className="shrink-0 text-teal-dark" />
              <MedicineLabel medicine={m} />
            </button>
          ))}
        </div>
      )}
      <MedicineSuggestBox
        pharmacyId={pharmacyId}
        items={catalog}
        stockIds={stockIds}
        value={query}
        onChange={setQuery}
        onPick={(m) => onDecide({ kind: 'medicine', medicine: m })}
        placeholder={t.pro.import.search}
        noMatch={t.pro.import.noResult}
        limit={6}
      />
      <div className="flex flex-wrap gap-2">
        <button type="button" aria-pressed={row.decision?.kind === 'new'} className={choiceClass(row.decision?.kind === 'new')} onClick={() => onDecide({ kind: 'new' })}>
          <Plus size={16} aria-hidden="true" />
          {tr.markNew}
        </button>
        <button type="button" aria-pressed={row.decision?.kind === 'skip'} className={choiceClass(row.decision?.kind === 'skip')} onClick={() => onDecide({ kind: 'skip' })}>
          <SkipForward size={16} aria-hidden="true" className="rtl:-scale-x-100" />
          {tr.skip}
        </button>
      </div>
    </div>
  )
}

function Row({
  row,
  catalog,
  pharmacyId,
  stockIds,
  onChange,
}: {
  row: ReviewRow
  catalog: CatalogMedicine[]
  pharmacyId: string
  stockIds: ReadonlySet<string>
  onChange: (next: ReviewRow) => void
}) {
  const { t } = useI18n()
  const ti = t.pro.import
  const tr = ti.review
  const [open, setOpen] = useState(false)
  const [quantityText, setQuantityText] = useState(row.quantity === null ? row.quantityText : String(row.quantity))
  const state = rowState(row)
  const error = rowError(row)
  const { icon: Icon, className } = LOOK[state]
  const automatic = row.decision?.kind === 'medicine' && row.match.status === 'confirmed' && row.decision.medicine.id === row.match.candidates[0].id

  return (
    <li className="flex flex-col gap-3 p-3 sm:p-4">
      <div className="flex items-start gap-3">
        <div className="min-w-0 flex-1">
          <p className="text-xs text-slate">
            <Template text={tr.line} values={{ line: <Num value={row.line} /> }} />
          </p>
          <p className="font-medium break-words">
            <bdi>
              {row.name || '—'}
              {row.form && <span className="text-slate"> · {row.form}</span>}
            </bdi>
          </p>
          <p className={`mt-1 flex flex-wrap items-center gap-x-1.5 text-sm ${className}`}>
            <Icon size={16} aria-hidden="true" className="shrink-0" />
            <span className="font-semibold">{tr[state]}</span>
            {state === 'confirmed' && row.decision?.kind === 'medicine' && (
              <span className="text-navy">
                <MedicineLabel medicine={row.decision.medicine} />{' '}
                <span className="text-slate">({automatic ? (row.match.by === 'barcode' ? tr.byBarcode : tr.byName) : tr.chosen})</span>
              </span>
            )}
            {state === 'new' && <span className="text-slate">{tr.newHint}</span>}
            {error && (
              <span className="text-navy">
                <Template text={ti.errors[error]} values={{ text: <bdi>{row.quantityText}</bdi> }} />
              </span>
            )}
          </p>
          {row.warnings.map((w) => (
            <p key={w} className="text-xs text-slate">
              <Template text={ti.warnings[w]} values={{ text: <bdi dir="ltr">{w === 'expiryIgnored' || w === 'expiryPast' ? row.expiryText : row.barcodeText}</bdi> }} />
            </p>
          ))}
        </div>
        <label className="flex w-20 shrink-0 flex-col gap-1 text-xs text-slate">
          {tr.quantity}
          <input
            dir="ltr"
            inputMode="numeric"
            value={quantityText}
            aria-invalid={error?.startsWith('quantity') || undefined}
            onChange={(e) => {
              setQuantityText(e.target.value)
              onChange({ ...row, quantityText: e.target.value, quantity: parseQuantity(e.target.value)?.value ?? null })
            }}
            className="h-11 w-full rounded-control border border-edge bg-white px-2 text-center text-base font-semibold text-navy tabular-nums focus-visible:outline-2 focus-visible:outline-navy aria-invalid:border-danger"
          />
        </label>
      </div>
      {state === 'suggested' || open ? (
        <Chooser
          row={row}
          catalog={catalog}
          pharmacyId={pharmacyId}
          stockIds={stockIds}
          onDecide={(decision) => {
            onChange({ ...row, decision })
            setOpen(false)
          }}
        />
      ) : null}
      {state !== 'suggested' && (
        <button type="button" aria-expanded={open} onClick={() => setOpen(!open)} className="min-h-11 self-start text-sm underline underline-offset-2">
          {open ? tr.close : tr.change}
        </button>
      )}
    </li>
  )
}

/** Compulsory: every suggestion needs a decision before the import can go on. */
export function ReviewStep({
  pharmacyId,
  stockIds,
  rows,
  ignored,
  catalog,
  onRows,
  onNext,
  onBack,
}: {
  pharmacyId: string
  stockIds: ReadonlySet<string>
  rows: ReviewRow[]
  ignored: number
  catalog: CatalogMedicine[]
  onRows: (update: (rows: ReviewRow[]) => ReviewRow[]) => void
  onNext: () => void
  onBack: () => void
}) {
  const { t } = useI18n()
  const ti = t.pro.import
  const tr = ti.review
  const counts = useMemo(() => {
    const c: Record<RowState, number> = { suggested: 0, error: 0, new: 0, confirmed: 0, skipped: 0 }
    for (const r of rows) c[rowState(r)] += 1
    return c
  }, [rows])
  const [filter, setFilter] = useState<RowState | 'all'>(() => STATES.find((s) => counts[s] > 0) ?? 'all')
  const [limit, setLimit] = useState(PAGE)
  // A line stays visible while it is being corrected, even when it leaves the filter.
  const [listed, setListed] = useState(() => linesOf(rows, filter))
  const visible = rows.filter((r) => listed.has(r.line))
  const pastCount = rows.filter((r) => r.warnings.includes('expiryPast') && rowState(r) !== 'skipped').length
  const clear = rows.filter((r) => rowState(r) === 'suggested' && r.match.candidates[0]?.strong)

  const choose = (next: RowState | 'all') => {
    setFilter(next)
    setLimit(PAGE)
    setListed(linesOf(rows, next))
  }
  const acceptClear = () => {
    const lines = new Set(clear.map((r) => r.line))
    onRows((all) => all.map((r) => (lines.has(r.line) ? { ...r, decision: { kind: 'medicine', medicine: r.match.candidates[0] } } : r)))
  }

  return (
    <section className="flex flex-col gap-4 rounded-card border border-edge bg-white p-4">
      <div>
        <h2 className="text-lg font-bold">{tr.title}</h2>
        <p className="text-sm text-slate">{tr.hint}</p>
        {ignored > 0 && (
          <p className="text-sm text-slate">
            <Template text={tr.ignored} values={{ lines: <Plural n={ignored} forms={ti.lines} /> }} />
          </p>
        )}
        {pastCount > 0 && (
          <p className="mt-1 flex items-start gap-1.5 text-sm font-semibold text-warn-ink">
            <TriangleAlert size={16} aria-hidden="true" className="mt-0.5 shrink-0" />
            <Template text={tr.pastDates} values={{ lines: <Plural n={pastCount} forms={ti.lines} /> }} />
          </p>
        )}
      </div>

      <div role="group" aria-label={tr.title} className="flex flex-wrap gap-2">
        {(['all', ...STATES] as const).map((s) => {
          const n = s === 'all' ? rows.length : counts[s]
          if (n === 0 && s !== filter) return null
          const Icon = s === 'all' ? null : LOOK[s].icon
          return (
            <button key={s} type="button" aria-pressed={filter === s} className={chipClass(filter === s)} onClick={() => choose(s)}>
              {Icon && s !== 'all' && <Icon size={16} aria-hidden="true" className={LOOK[s].className} />}
              {tr[s]}
              <span className="tabular-nums">
                <Num value={n} />
              </span>
            </button>
          )
        })}
      </div>

      {clear.length > 0 && (
        <div className="flex flex-col gap-2 rounded-control bg-mist p-3">
          <p className="text-sm">{tr.acceptClearHint}</p>
          <Button type="button" variant="secondary" className="self-start" onClick={acceptClear}>
            <CheckCheck size={18} aria-hidden="true" />
            {tr.acceptClear}
            <Num value={clear.length} />
          </Button>
        </div>
      )}

      {visible.length === 0 ? (
        <p className="text-sm text-slate">{tr.nothing}</p>
      ) : (
        <ul className="divide-y divide-edge rounded-control border border-edge">
          {visible.slice(0, limit).map((r) => (
            <Row key={r.line} row={r} catalog={catalog} pharmacyId={pharmacyId} stockIds={stockIds} onChange={(next) => onRows((all) => all.map((x) => (x.line === next.line ? next : x)))} />
          ))}
        </ul>
      )}
      {visible.length > limit && (
        <Button type="button" variant="secondary" className="self-center" onClick={() => setLimit(limit + PAGE)}>
          {tr.more}
        </Button>
      )}

      {counts.suggested > 0 && (
        <p role="status" className="inline-flex items-center gap-2 text-sm text-warn-ink">
          <CircleHelp size={16} aria-hidden="true" className="shrink-0" />
          <span>
            <Template text={tr.undecided} values={{ lines: <Plural n={counts.suggested} forms={ti.lines} /> }} />
          </span>
        </p>
      )}
      <div className="flex flex-wrap gap-2">
        <Button type="button" disabled={counts.suggested > 0 || counts.confirmed + counts.new === 0} onClick={onNext}>
          {ti.next}
        </Button>
        <Button type="button" variant="secondary" onClick={onBack}>
          {ti.back}
        </Button>
      </div>
    </section>
  )
}

function linesOf(rows: ReviewRow[], filter: RowState | 'all'): Set<number> {
  return new Set(rows.filter((r) => filter === 'all' || rowState(r) === filter).map((r) => r.line))
}
