import { FileUp, LoaderCircle, Undo2 } from 'lucide-react'
import { useCallback, useEffect, useRef, useState, type ChangeEvent } from 'react'
import { Alert, Button } from '../../components/Form'
import { DateText, Money, Num, TimeOfDay } from '../../components/Numbers'
import {
  applyGti,
  getLastGti,
  previewGti,
  undoGti,
  type GtiCounts,
  type GtiKind,
  type GtiLast,
  type GtiParty,
  type GtiPreview,
  type GtiRow,
} from '../../data'
import { useI18n } from '../../i18n/context'
import { proErrorMessage } from '../errors'
import { ACCEPTED_FILES, extractTables } from '../import/extract'
import { ImportFileError } from '../import/types'
import { parseGtiFile } from './gtiParse'

const KINDS: GtiKind[] = ['supplier', 'customer', 'ignore']

type Loaded = { fileName: string; rows: GtiRow[]; preview: GtiPreview; /** One per file: sent twice, applied once. */ syncId: string }

function Count({ label, value }: { label: string; value: number }) {
  return (
    <div className="flex flex-1 basis-32 flex-col gap-1 rounded-control bg-mist p-3">
      <dt className="text-sm">{label}</dt>
      <dd className="text-2xl font-extrabold tabular-nums">
        <Num value={value} />
      </dd>
    </div>
  )
}

/** GTI's payments file: read here, previewed, each new name classified once, applied in one go, undone within 24 h. */
export function GtiSync({ pharmacyId }: { pharmacyId: string }) {
  const { t } = useI18n()
  const tg = t.parties.gti
  const input = useRef<HTMLInputElement>(null)
  const [loaded, setLoaded] = useState<Loaded | null>(null)
  const [classes, setClasses] = useState<Record<string, GtiKind>>({})
  const [done, setDone] = useState<GtiCounts | null>(null)
  const [last, setLast] = useState<GtiLast | null>(null)
  const [asking, setAsking] = useState(false)
  const [undone, setUndone] = useState(false)
  const [busy, setBusy] = useState<'reading' | 'applying' | 'undoing' | null>(null)
  const [error, setError] = useState<string | null>(null)

  const loadLast = useCallback(async () => {
    try {
      setLast(await getLastGti(pharmacyId))
    } catch (e) {
      setError(proErrorMessage(e, t))
    }
  }, [pharmacyId, t])
  useEffect(() => {
    void loadLast()
  }, [loadLast])

  const read = async (event: ChangeEvent<HTMLInputElement>) => {
    const file = event.target.files?.[0]
    event.target.value = ''
    if (!file) return
    setBusy('reading')
    setError(null)
    setDone(null)
    setUndone(false)
    setLoaded(null)
    try {
      const parsed = parseGtiFile(await extractTables(file))
      if (!parsed) {
        setError(tg.notRecognised)
      } else {
        const preview = await previewGti(pharmacyId, parsed.rows)
        const initial: Record<string, GtiKind> = {}
        for (const p of preview.parties) {
          const kind = p.kind ?? p.suggestion
          if (kind) initial[p.key] = kind
        }
        setClasses(initial)
        setLoaded({ fileName: file.name, rows: parsed.rows, preview, syncId: crypto.randomUUID() })
      }
    } catch (e) {
      setError(e instanceof ImportFileError ? t.pro.errors.gti_file_invalid : proErrorMessage(e, t))
    }
    setBusy(null)
  }

  const apply = async () => {
    if (!loaded) return
    setBusy('applying')
    setError(null)
    try {
      const counts = await applyGti(
        pharmacyId,
        loaded.syncId,
        loaded.fileName,
        loaded.rows,
        loaded.preview.parties.map((p) => ({ key: p.key, kind: classes[p.key] })),
      )
      setDone(counts)
      setLoaded(null)
      await loadLast()
    } catch (e) {
      setError(proErrorMessage(e, t))
    }
    setBusy(null)
  }

  const undo = async () => {
    if (!last) return
    setBusy('undoing')
    setError(null)
    try {
      await undoGti(pharmacyId, last.sync_id)
      setUndone(true)
      setDone(null)
      await loadLast()
    } catch (e) {
      setError(proErrorMessage(e, t))
    }
    setAsking(false)
    setBusy(null)
  }

  const parties = loaded?.preview.parties ?? []
  const fresh = parties.filter((p) => p.kind === null)
  const known = parties.filter((p) => p.kind !== null)
  const missing = parties.filter((p) => !classes[p.key]).length
  const sum = (key: 'new' | 'updated' | 'unchanged' | 'lines', keep: (kind: GtiKind | undefined) => boolean) =>
    parties.reduce((n, p) => n + (keep(classes[p.key]) ? p[key] : 0), 0)
  const counted = (kind: GtiKind | undefined) => kind !== 'ignore'

  const choose = (party: GtiParty) => (
    <li key={party.key} className="flex flex-col gap-2 rounded-control border border-edge bg-white p-3">
      <p className="flex flex-wrap justify-between gap-2">
        <bdi className="min-w-0 font-bold break-words">{party.name}</bdi>
        <span className="text-sm text-slate">
          <Num value={party.lines} /> {tg.lines} · <Money value={party.amount} />
        </span>
      </p>
      {party.directory && (
        <p className="text-sm font-semibold text-teal-dark">
          {tg.inDirectory}: <bdi>{party.directory}</bdi>
        </p>
      )}
      <div role="group" aria-label={party.name} className="flex flex-wrap gap-2">
        {KINDS.map((kind) => (
          <button
            key={kind}
            type="button"
            aria-pressed={classes[party.key] === kind}
            onClick={() => setClasses((c) => ({ ...c, [party.key]: kind }))}
            className="min-h-11 flex-1 rounded-control border-2 border-edge bg-white px-3 text-sm font-bold aria-pressed:border-navy aria-pressed:bg-navy aria-pressed:text-white"
          >
            {tg.classes[kind]}
          </button>
        ))}
      </div>
    </li>
  )

  return (
    <div className="mb-4 flex flex-col gap-4">
      <section className="flex flex-col gap-3 rounded-card border border-edge bg-white p-4">
        <p>{tg.hint}</p>
        <p className="text-sm text-slate">{tg.history}</p>
        <input ref={input} type="file" accept={ACCEPTED_FILES} className="sr-only" tabIndex={-1} onChange={(e) => void read(e)} />
        <Button type="button" className="self-start" loading={busy === 'reading'} loadingLabel={tg.reading} onClick={() => input.current?.click()}>
          <FileUp size={18} aria-hidden="true" />
          {loaded || done ? tg.another : tg.choose}
        </Button>
      </section>

      {error && <Alert kind="error">{error}</Alert>}

      {loaded && (
        <>
          <section className="flex flex-col gap-3 rounded-card border border-edge bg-white p-4">
            <h2 className="text-lg font-bold">
              {tg.preview} · <bdi className="text-sm font-normal text-slate">{loaded.fileName}</bdi>
            </h2>
            <dl className="flex flex-wrap gap-2">
              <Count label={tg.newParties} value={fresh.filter((p) => classes[p.key] !== 'ignore').length} />
              <Count label={tg.newInvoices} value={sum('new', counted)} />
              <Count label={tg.updated} value={sum('updated', counted)} />
              <Count label={tg.unchanged} value={sum('unchanged', counted)} />
              <Count label={tg.ignored} value={sum('lines', (k) => k === 'ignore')} />
              <Count label={tg.leftOut} value={loaded.preview.left_out} />
            </dl>
          </section>

          {fresh.length > 0 && (
            <section className="flex flex-col gap-2">
              <h2 className="text-lg font-bold">{tg.classify}</h2>
              {missing > 0 && (
                <div className="flex flex-wrap items-center gap-2 text-sm">
                  <span>{tg.restAre}</span>
                  {KINDS.map((kind) => (
                    <button
                      key={kind}
                      type="button"
                      onClick={() => setClasses((c) => ({ ...Object.fromEntries(fresh.map((p) => [p.key, kind])), ...c }))}
                      className="min-h-10 rounded-control border border-edge bg-white px-3 font-semibold hover:bg-mist"
                    >
                      {tg.classes[kind]}
                    </button>
                  ))}
                </div>
              )}
              <ul className="grid gap-2 lg:grid-cols-2">{fresh.map(choose)}</ul>
            </section>
          )}

          {known.length > 0 && (
            <details className="rounded-card border border-edge bg-white p-3">
              <summary className="min-h-10 cursor-pointer font-bold">
                {tg.saved} (<Num value={known.length} />)
              </summary>
              <ul className="mt-2 grid gap-2 lg:grid-cols-2">{known.map(choose)}</ul>
            </details>
          )}

          <div className="sticky bottom-24 z-20 flex flex-col gap-2 rounded-card border border-edge bg-white p-3 shadow-float lg:bottom-3">
            {missing > 0 && (
              <p className="font-semibold text-warn-ink">
                {tg.left} <Num value={missing} />
              </p>
            )}
            <Button type="button" loading={busy === 'applying'} disabled={missing > 0} onClick={() => void apply()} className="h-14 text-lg">
              {tg.apply}
            </Button>
          </div>
        </>
      )}

      {done && (
        <section role="status" className="flex flex-col gap-3 rounded-card border border-teal bg-teal-soft p-4">
          <p className="font-bold">{tg.done}</p>
          <dl className="flex flex-wrap gap-2">
            <Count label={tg.newInvoices} value={done.new} />
            <Count label={tg.updated} value={done.updated} />
            <Count label={tg.unchanged} value={done.unchanged} />
            <Count label={tg.suppliersCreated} value={done.suppliers_created} />
            <Count label={tg.customersCreated} value={done.customers_created} />
            <Count label={tg.linked} value={done.linked} />
          </dl>
        </section>
      )}

      {undone && <Alert kind="success">{tg.undone}</Alert>}
      {last && (
        <section className="flex flex-col gap-2 rounded-card border border-edge bg-white p-4">
          <p className="text-sm text-slate">
            {tg.last}: <DateText day={last.at.slice(0, 10)} /> <TimeOfDay iso={last.at} /> · <bdi>{last.file_name ?? '—'}</bdi>
          </p>
          {!last.can_undo ? null : asking ? (
            <div className="flex flex-col gap-2 rounded-control bg-warn-soft p-3">
              <p className="text-sm font-medium">{tg.undoConfirm}</p>
              <div className="flex flex-wrap gap-2">
                <Button type="button" loading={busy === 'undoing'} onClick={() => void undo()}>
                  {tg.undo}
                </Button>
                <Button type="button" variant="secondary" disabled={busy !== null} onClick={() => setAsking(false)}>
                  {t.bgte.back}
                </Button>
              </div>
            </div>
          ) : (
            <Button type="button" variant="secondary" className="self-start" onClick={() => setAsking(true)}>
              <Undo2 size={18} aria-hidden="true" />
              {tg.undo}
            </Button>
          )}
        </section>
      )}
      {busy === 'applying' && (
        <p role="status" className="inline-flex items-center gap-2 text-slate">
          <LoaderCircle size={18} aria-hidden="true" className="motion-safe:animate-spin" />
          {t.common.loading}
        </p>
      )}
    </div>
  )
}
