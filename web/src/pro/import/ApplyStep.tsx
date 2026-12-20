import { CircleX, PackageCheck, PackagePlus, RefreshCw } from 'lucide-react'
import { useId, useMemo, useRef, useState, type ReactNode } from 'react'
import { Alert, Button } from '../../components/Form'
import { Ltr, Num } from '../../components/Numbers'
import { Plural, Template } from '../../components/Template'
import { importStockBatch, DataError, startStockImport, type ImportMode } from '../../data'
import { useI18n } from '../../i18n/context'
import { proErrorMessage } from '../errors'
import { BATCH_SIZE, buildPlan, toBatches, type ReviewRow } from './review'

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
  onDone,
  onBack,
}: {
  pharmacyId: string
  fileName: string
  rows: ReviewRow[]
  stock: Map<string, number>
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
  const batches = useMemo(() => toBatches(plan.items), [plan])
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
        <Button type="button" disabled={plan.items.length === 0 || plan.tooHigh.length > 0} onClick={() => void apply()}>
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
