import { BadgeCheck, CircleCheck, LoaderCircle, PackageCheck, Search, Trash2 } from 'lucide-react'
import { useDeferredValue, useState } from 'react'
import { Alert, Button } from '../components/Form'
import { DayText, Num } from '../components/Numbers'
import { Plural, Template } from '../components/Template'
import { BottomSheet } from '../components/ui/BottomSheet'
import {
  applyRegistryRelease,
  decideRegistryLines,
  decideRegistryMedicine,
  deleteRegistryDraft,
  getRegistryLines,
  getRegistryMedicines,
  REGISTRY_PAGE_SIZE,
  type RegistryCounts,
  type RegistryKind,
  type RegistryLine,
  type RegistryMedicine,
  type RegistryRelease,
} from '../data'
import { useLiveQuery } from '../hooks/useLiveQuery'
import { useI18n } from '../i18n/context'
import { proErrorMessage } from '../pro/errors'
import { LineItem, MedicineItem } from './RegistryItems'

/** What needs a decision first, then what changes, then the rest. */
const KINDS: RegistryKind[] = ['review', 'unmatched', 'left', 'price_changed', 'new', 'merged', 'returned', 'unchanged', 'duplicate', 'skipped']
/** Always shown, even at 0: the answer the supervisor looks for. */
const MAIN: RegistryKind[] = ['new', 'price_changed', 'left', 'unchanged', 'review']

type Items = { total: number } & ({ type: 'lines'; items: RegistryLine[] } | { type: 'medicines'; items: RegistryMedicine[] })

async function loadItems(releaseId: string, kind: RegistryKind, search: string, page: number): Promise<Items> {
  return kind === 'left' || kind === 'unmatched'
    ? { type: 'medicines', ...(await getRegistryMedicines(releaseId, kind, search, page)) }
    : { type: 'lines', ...(await getRegistryLines(releaseId, kind, search, page)) }
}

const ready = (c: RegistryCounts) => c.new + c.merged + c.price_changed + c.returned + c.unchanged - c.applied

/** One edition: counts, lists, decisions, then "apply". */
export function ReleaseView({ release, onChange, onDeleted }: { release: RegistryRelease; onChange: () => Promise<RegistryRelease | undefined>; onDeleted: () => void }) {
  const { t } = useI18n()
  const tr = t.admin.registry
  const [counts, setCounts] = useState<RegistryCounts>(release)
  const [kind, setKind] = useState<RegistryKind>(() => KINDS.find((k) => release[k] > 0) ?? 'new')
  const [query, setQuery] = useState('')
  const [page, setPage] = useState(0)
  const [busy, setBusy] = useState(false)
  const [applying, setApplying] = useState(false)
  const [confirming, setConfirming] = useState(false)
  const [done, setDone] = useState<number | null>(null)
  const [error, setError] = useState<string | null>(null)
  const search = useDeferredValue(query.trim())
  const list = useLiveQuery(`${release.id}|${kind}|${page}|${search}`, () => loadItems(release.id, kind, search, page))

  const applied = counts.applied_at !== null
  const waiting = ready(counts)
  const suggestions = counts.unmatched_with_suggestion + counts.left_with_suggestion

  const show = (next: RegistryKind) => {
    setKind(next)
    setPage(0)
    setQuery('')
  }

  const decide = async (call: () => Promise<RegistryCounts>) => {
    setBusy(true)
    setError(null)
    setDone(null)
    try {
      setCounts(await call())
    } catch (e) {
      setError(proErrorMessage(e, t))
    }
    await list.reload()
    setBusy(false)
  }

  const apply = async () => {
    setConfirming(false)
    setApplying(true)
    setError(null)
    setDone(null)
    try {
      const next = await applyRegistryRelease(release.id)
      setDone(next.applied - counts.applied)
      setCounts(next)
    } catch (e) {
      setError(proErrorMessage(e, t))
    }
    // After a lost answer, the list of editions says whether it was applied.
    const fresh = await onChange()
    if (fresh) setCounts(fresh)
    await list.reload()
    setApplying(false)
  }

  const remove = async () => {
    if (!window.confirm(tr.deleteConfirm)) return
    setBusy(true)
    try {
      await deleteRegistryDraft(release.id)
      onDeleted()
    } catch (e) {
      setError(proErrorMessage(e, t))
      setBusy(false)
    }
  }

  const data = list.state === 'ok' ? list.data : null
  const pages = data ? Math.ceil(data.total / REGISTRY_PAGE_SIZE) : 0

  return (
    <>
      <section aria-label={tr.summary} className="flex flex-col gap-4 rounded-card border border-edge bg-white p-4">
        <p className={`inline-flex items-center gap-2 font-semibold ${applied ? 'text-teal-dark' : ''}`}>
          {applied ? <BadgeCheck size={20} aria-hidden="true" /> : null}
          <span>
            {counts.applied_at ? (
              <Template text={tr.appliedOn} values={{ date: <DayText day={counts.applied_at.slice(0, 10)} /> }} />
            ) : (
              tr.draftHint
            )}
          </span>
        </p>
        <div role="group" aria-label={tr.lists} className="grid grid-cols-2 gap-2 sm:grid-cols-3 lg:grid-cols-5">
          {KINDS.filter((k) => counts[k] > 0 || MAIN.includes(k) || k === kind).map((k) => (
            <button
              key={k}
              type="button"
              aria-pressed={k === kind}
              onClick={() => show(k)}
              className={`flex min-h-20 flex-col justify-between gap-1 rounded-control p-3 text-start focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-teal ${
                k === kind ? 'bg-navy text-white' : k === 'review' && counts.review > 0 ? 'bg-warn-soft hover:brightness-97' : 'bg-mist hover:bg-teal-soft'
              }`}
            >
              <span className="text-2xl leading-none font-extrabold tabular-nums">
                <Num value={counts[k]} />
              </span>
              <span className="text-sm leading-snug">{tr.kinds[k]}</span>
            </button>
          ))}
        </div>
      </section>

      {error && <Alert kind="error">{error}</Alert>}
      {done !== null && (
        <Alert kind="success">
          <Template text={tr.done} values={{ medicines: <Plural n={done} forms={t.pro.import.medicines} /> }} />
        </Alert>
      )}

      {(!applied || waiting > 0) && (
        <section className="flex flex-col gap-3 rounded-card border border-edge bg-white p-4">
          {applying ? (
            <p role="status" className="inline-flex items-center gap-2 font-semibold">
              <LoaderCircle size={18} aria-hidden="true" className="motion-safe:animate-spin" />
              {tr.applying}
            </p>
          ) : (
            <div className="flex flex-wrap items-center gap-2">
              <Button type="button" disabled={busy || waiting === 0} onClick={() => setConfirming(true)}>
                <PackageCheck size={18} aria-hidden="true" />
                {tr.apply}
              </Button>
              {!applied && (
                <Button type="button" variant="secondary" disabled={busy} onClick={() => void remove()}>
                  <Trash2 size={18} aria-hidden="true" />
                  {tr.deleteDraft}
                </Button>
              )}
            </div>
          )}
        </section>
      )}

      <section className="flex flex-col rounded-card border border-edge bg-white">
        <div className="flex flex-col gap-3 p-4">
          <div>
            <h2 className="text-lg">{tr.kinds[kind]}</h2>
            <p className="text-sm text-slate">{tr.kindHints[kind]}</p>
          </div>
          {(counts[kind] > 10 || query) && (
            <div className="relative">
              <Search size={18} aria-hidden="true" className="pointer-events-none absolute inset-y-0 start-3 my-auto text-slate" />
              <input
                type="search"
                aria-label={tr.search}
                placeholder={tr.search}
                autoComplete="off"
                value={query}
                onChange={(e) => {
                  setQuery(e.target.value)
                  setPage(0)
                }}
                className="h-11 w-full rounded-control border border-edge bg-white ps-10 pe-3 placeholder:text-slate focus-visible:outline-2 focus-visible:outline-navy"
              />
            </div>
          )}
        </div>
        {list.state === 'error' ? (
          <div className="p-4 pt-0">
            <Alert kind="error">{t.pro.errors.network}</Alert>
          </div>
        ) : data === null ? (
          <p role="status" className="inline-flex items-center gap-2 border-t border-edge p-4 text-slate">
            <LoaderCircle size={18} aria-hidden="true" className="motion-safe:animate-spin" />
            {t.common.loading}
          </p>
        ) : data.items.length === 0 ? (
          <p className="inline-flex items-center gap-2 border-t border-edge p-4 text-slate">
            <CircleCheck size={18} aria-hidden="true" />
            {query ? tr.noMatch : tr.nothing}
          </p>
        ) : (
          <ul className="divide-y divide-edge border-t border-edge">
            {data.type === 'lines'
              ? data.items.map((l) => (
                  <LineItem key={l.n} line={l} exactCopy={kind === 'duplicate'} busy={busy || applying} onDecide={(d) => void decide(() => decideRegistryLines(release.id, [l.n], d))} />
                ))
              : data.items.map((m) => (
                  <MedicineItem
                    key={m.medicine_id}
                    medicine={m}
                    closed={applied}
                    busy={busy || applying}
                    onDecide={(d) => void decide(() => decideRegistryMedicine(release.id, m.medicine_id, d))}
                  />
                ))}
          </ul>
        )}
        {pages > 1 && (
          <nav aria-label={tr.pages} className="flex items-center justify-between gap-3 border-t border-edge p-4">
            <Button type="button" variant="secondary" disabled={page === 0} onClick={() => setPage((p) => p - 1)}>
              {tr.previous}
            </Button>
            <span className="text-sm text-slate">
              <Template text={tr.page} values={{ page: <Num value={page + 1} />, pages: <Num value={pages} /> }} />
            </span>
            <Button type="button" variant="secondary" disabled={page + 1 >= pages} onClick={() => setPage((p) => p + 1)}>
              {tr.next}
            </Button>
          </nav>
        )}
      </section>

      <BottomSheet open={confirming} onClose={() => setConfirming(false)} title={tr.confirmTitle}>
        <ul className="flex list-disc flex-col gap-1.5 ps-5">
          {(['new', 'merged', 'price_changed', 'returned', 'left'] as const)
            .filter((k) => counts[k] > 0 && !(applied && k === 'left'))
            .map((k) => (
              <li key={k}>
                {tr.kinds[k]}: <strong><Num value={counts[k]} /></strong>
              </li>
            ))}
        </ul>
        <p className="mt-3 text-sm text-slate">{tr.confirmSafe}</p>
        {counts.review > 0 && (
          <p className="mt-3 rounded-control bg-warn-soft p-3 text-sm">
            <Template text={tr.confirmReview} values={{ lines: <Plural n={counts.review} forms={t.pro.import.lines} /> }} />
          </p>
        )}
        {suggestions > 0 && !applied && (
          <p className="mt-3 rounded-control bg-warn-soft p-3 text-sm">
            <Template text={tr.confirmSuggestions} values={{ medicines: <Plural n={suggestions} forms={t.pro.import.medicines} /> }} />
          </p>
        )}
        <div className="mt-4 flex flex-wrap gap-2">
          <Button type="button" onClick={() => void apply()}>
            <PackageCheck size={18} aria-hidden="true" />
            {tr.confirmApply}
          </Button>
          <Button type="button" variant="secondary" onClick={() => setConfirming(false)}>
            {tr.cancel}
          </Button>
        </div>
      </BottomSheet>
    </>
  )
}
