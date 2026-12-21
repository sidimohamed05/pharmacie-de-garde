import { CircleX, PackageCheck, PackagePlus, RefreshCw, TriangleAlert } from 'lucide-react'
import { useId, useMemo, useRef, useState, type ReactNode } from 'react'
import { Alert, Button } from '../../components/Form'
import { Ltr, Num } from '../../components/Numbers'
import { Plural, Template } from '../../components/Template'
import { importStockBatch, DataError, startStockImport, type ImportMode } from '../../data'
import { useI18n } from '../../i18n/context'
import { proErrorMessage } from '../errors'
import { parsePrice, priceDraft } from '../price'
import { BATCH_SIZE, buildPlan, priceOf, toBatches, type PriceContext, type PriceSource, type ReviewRow } from './review'

const SHOWN = 100

function Count({ icon, label, value, tone }: { icon: ReactNode; label: string; value: number; tone: string }) {
  return (
    <div className={`flex flex-1 flex-col gap-1 rounded-control p-3 ${tone}`}>
      <dt className="inline-flex items-center gap-1.5 text-sm">
        {icon}
        {label}
      </dt>
      <dd className="text-2xl font-extrabold tabular-nums">
        <Num value={value} />
      </dd>
    </div>
  )
}

/** `locked`: something is or may be applied (lost answer), so only this same import can go on. */
type Failure = { done: number; message: string; lines: number[]; locked: boolean }

/** Last look ("X added, Y updated, Z errors"), then the import in batches. */
export function ApplyStep({
  pharmacyId,
  fileName,
  rows,
  stock,
  stockPrices,
  official,
  onDone,
  onBack,
}: {
  pharmacyId: string
  fileName: string
  rows: ReviewRow[]
  stock: Map<string, number>
  /** Sale prices in the stock now (027). */
  stockPrices: Map<string, number | null>
  /** Official prices of the registry. */
  official: Map<string, number | null>
  onDone: (result: { added: number; updated: number }) => void
  onBack: () => void
}) {
  const { t } = useI18n()
  const ti = t.pro.import
  const ta = ti.apply
  const id = useId()
  const [mode, setMode] = useState<ImportMode>('replace')
  const plan = useMemo(() => buildPlan(rows, stock, mode), [rows, stock, mode])
  const [progress, setProgress] = useState<number | null>(null)
  const [failure, setFailure] = useState<Failure | null>(null)
  // Kept between attempts: a batch already applied is never applied twice.
  const session = useRef<{ importId: string; done: number } | null>(null)
  // Prices typed by the owner for the lines with none (first line of the item → text).
  const [typedText, setTypedText] = useState<Record<number, string>>({})
  const ctx = useMemo<PriceContext>(() => {
    const typed = new Map<number, number>()
    for (const [line, text] of Object.entries(typedText)) {
      const p = parsePrice(text)
      if (p !== null) typed.set(Number(line), p)
    }
    return { stockPrices, official, typed }
  }, [stockPrices, official, typedText])
  const sources = useMemo(() => {
    const count: Record<PriceSource, number> = { file: 0, kept: 0, official: 0, typed: 0, missing: 0 }
    for (const i of plan.items) count[priceOf(i, ctx).source] += 1
    return count
  }, [plan, ctx])
  // Asked once: an item stays in this list while its price is typed (it does not jump away).
  const toAsk = useMemo(() => plan.items.filter((i) => priceOf(i, { ...ctx, typed: new Map() }).source === 'missing'), [plan, ctx])
  const batches = useMemo(() => toBatches(plan.items, ctx), [plan, ctx])
  const started = failure?.locked ?? false

  const apply = async () => {
    setFailure(null)
    setProgress(session.current?.done ?? 0)
    try {
      session.current ??= { importId: await startStockImport(pharmacyId, mode, fileName, batches.length), done: 0 }
      const current = session.current
      for (let b = current.done; b < batches.length; b++) {
        await importStockBatch(current.importId, b + 1, batches[b])
        current.done = b + 1
        setProgress(b + 1)
      }
    } catch (error) {
      const done = session.current?.done ?? 0
      const index = Number((error instanceof DataError ? (error.details ?? '') : '').match(/^row (\d+)$/)?.[1])
      // Refused by the server before anything was applied: the mode or the lines may still change.
      if (done === 0 && error instanceof DataError && error.code === 'rejected') session.current = null
      setFailure({ done, message: proErrorMessage(error, t), lines: plan.items[done * BATCH_SIZE + index - 1]?.lines ?? [], locked: session.current !== null })
      setProgress(null)
      return
    }
    onDone({ added: plan.added, updated: plan.updated })
  }

  if (progress !== null) {
    return (
      <section aria-live="polite" className="flex flex-col gap-3 rounded-card border border-edge bg-white p-4">
        <p className="font-semibold">
          <Template text={ta.progress} values={{ done: <Num value={progress} />, total: <Num value={batches.length} /> }} />
        </p>
        <div className="h-3 overflow-hidden rounded-full bg-mist">
          <div className="h-full rounded-full bg-teal transition-[width]" style={{ width: `${(progress / batches.length) * 100}%` }} />
        </div>
        <p className="text-sm text-slate">{ta.keepOpen}</p>
      </section>
    )
  }

  return (
    <section className="flex flex-col gap-4 rounded-card border border-edge bg-white p-4">
      <h2 className="text-lg font-bold">{ta.title}</h2>

      <fieldset className="flex flex-col gap-2" disabled={started}>
        <legend className="mb-2 text-sm font-medium">{ti.modeLabel}</legend>
        {(['replace', 'add'] as const).map((m) => (
          <label
            key={m}
            className={`flex cursor-pointer items-start gap-3 rounded-control border p-3 ${
              mode === m ? 'border-teal bg-teal-soft' : 'border-edge hover:border-teal'
            }`}
          >
            <input
              type="radio"
              name={id}
              value={m}
              checked={mode === m}
              onChange={() => {
                session.current = null
                setMode(m)
              }}
              className="mt-1 accent-navy"
            />
            <span className="flex flex-col">
              <span className="font-medium">{m === 'replace' ? ti.modeReplace : ti.modeAdd}</span>
              <span className="text-sm text-slate">{m === 'replace' ? ti.modeReplaceHint : ti.modeAddHint}</span>
            </span>
          </label>
        ))}
      </fieldset>

      <dl className="flex flex-wrap gap-2">
        <Count icon={<PackagePlus size={16} aria-hidden="true" />} label={ta.added} value={plan.added} tone="bg-teal-soft" />
        <Count icon={<RefreshCw size={16} aria-hidden="true" />} label={ta.updated} value={plan.updated} tone="bg-mist" />
        <Count icon={<CircleX size={16} aria-hidden="true" />} label={ta.errors} value={plan.errors} tone={plan.errors > 0 ? 'bg-danger-soft text-danger' : 'bg-mist'} />
      </dl>
      <ul className="flex list-disc flex-col gap-1 ps-5 text-sm text-slate empty:hidden">
        {plan.created > 0 && (
          <li>
            <Template text={ta.created} values={{ medicines: <Plural n={plan.created} forms={ti.medicines} /> }} />
          </li>
        )}
        {plan.merged > 0 && (
          <li>
            <Template text={ta.merged} values={{ lines: <Plural n={plan.merged + plan.items.filter((i) => i.lines.length > 1).length} forms={ti.lines} /> }} />
          </li>
        )}
        {plan.skipped > 0 && (
          <li>
            <Template text={ta.skipped} values={{ lines: <Plural n={plan.skipped} forms={ti.lines} /> }} />
          </li>
        )}
        {plan.errors > 0 && <li>{ta.errorsHint}</li>}
      </ul>

      <details className="rounded-control border border-edge">
        <summary className="flex min-h-11 cursor-pointer items-center px-3 text-sm font-medium">{ta.changes}</summary>
        <ul className="max-h-96 divide-y divide-edge overflow-y-auto border-t border-edge">
          {plan.items.slice(0, SHOWN).map((i) => (
            <li key={i.lines[0]} className="flex items-center gap-3 px-3 py-2 text-sm">
              <span className="min-w-0 flex-1">
                <bdi>
                  <span className="font-medium">{i.name}</span>
                  {i.form && <span className="text-slate"> · {i.form}</span>}
                </bdi>
              </span>
              <span className="shrink-0 text-end">
                {i.current === null && <span className="block text-xs text-slate">{ta.newInStock}</span>}
                <Ltr className="font-semibold tabular-nums">
                  {i.current !== null && (
                    <span className="font-normal text-slate">
                      <Num value={i.current} /> →{' '}
                    </span>
                  )}
                  <Num value={i.result} />
                </Ltr>
              </span>
            </li>
          ))}
          {plan.items.length > SHOWN && <li className="px-3 py-2 text-slate">…</li>}
        </ul>
      </details>

      {plan.items.length > 0 && (
        <p className="text-sm text-slate">
          <Template
            text={ta.priceSources}
            values={{ file: <Num value={sources.file} />, kept: <Num value={sources.kept} />, official: <Num value={sources.official} />, typed: <Num value={sources.typed} /> }}
          />
        </p>
      )}

      {toAsk.length > 0 && (
        <fieldset className="flex flex-col gap-3 rounded-control border border-warn-ink/40 bg-warn-soft p-3" disabled={started}>
          <legend className="sr-only">{ta.pricesTitle}</legend>
          <p className="flex items-start gap-2 text-sm text-warn-ink">
            <TriangleAlert size={18} aria-hidden="true" className="mt-0.5 shrink-0" />
            <span>
              <span className="font-bold">{ta.pricesTitle}</span> · {ta.pricesText}
            </span>
          </p>
          <ul className="flex max-h-96 flex-col divide-y divide-edge overflow-y-auto rounded-control bg-white">
            {toAsk.map((i) => {
              const text = typedText[i.lines[0]] ?? ''
              const invalid = text !== '' && parsePrice(text) === null
              return (
                <li key={i.lines[0]} className="flex flex-wrap items-center gap-3 px-3 py-2 text-sm">
                  <label htmlFor={`${id}-p-${i.lines[0]}`} className="min-w-40 flex-1">
                    <bdi>
                      <span className="font-medium">{i.name}</span>
                      {i.form && <span className="text-slate"> · {i.form}</span>}
                    </bdi>
                  </label>
                  <span className="flex items-center gap-1.5">
                    <input
                      id={`${id}-p-${i.lines[0]}`}
                      inputMode="decimal"
                      dir="ltr"
                      autoComplete="off"
                      placeholder="150"
                      aria-invalid={invalid || undefined}
                      value={text}
                      onChange={(e) => setTypedText((m) => ({ ...m, [i.lines[0]]: priceDraft(e.target.value) }))}
                      className={`h-10 w-28 rounded-control border bg-white px-2 text-center tabular-nums focus-visible:outline-2 focus-visible:outline-navy ${invalid ? 'border-danger' : 'border-edge'}`}
                    />
                    <span className="text-xs text-slate">{t.units.currency}</span>
                  </span>
                </li>
              )
            })}
          </ul>
          {sources.missing > 0 && (
            <p className="text-sm font-semibold text-warn-ink">
              <Template text={ta.pricesLeft} values={{ n: <Num value={sources.missing} /> }} />
            </p>
          )}
        </fieldset>
      )}

      {plan.tooHigh.length > 0 && (
        <Alert kind="error">
          <Template text={ta.tooHigh} values={{ name: <bdi>{plan.tooHigh[0].name}</bdi> }} />
        </Alert>
      )}
      {failure && (
        <Alert kind="error">
          {failure.lines.length > 0 ? (
            <Template text={ta.row} values={{ line: <Num value={failure.lines[0]} />, message: failure.message }} />
          ) : (
            failure.message
          )}
          {failure.done > 0 && (
            <p>
              <Template text={ta.stopped} values={{ done: <Num value={failure.done} />, total: <Num value={batches.length} /> }} />
            </p>
          )}
        </Alert>
      )}

      <div className="flex flex-wrap gap-2">
        <Button type="button" disabled={plan.items.length === 0 || plan.tooHigh.length > 0 || sources.missing > 0} onClick={() => void apply()}>
          <PackageCheck size={18} aria-hidden="true" />
          {started ? ta.retry : ta.button}
        </Button>
        {!started && (
          <Button type="button" variant="secondary" onClick={onBack}>
            {ti.back}
          </Button>
        )}
      </div>
    </section>
  )
}
