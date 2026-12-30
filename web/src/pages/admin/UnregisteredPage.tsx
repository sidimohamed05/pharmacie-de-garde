import { Ban, Link2, LoaderCircle, PackageX, Sparkles, Undo2 } from 'lucide-react'
import { useCallback, useEffect, useState } from 'react'
import { Alert, Button, TextField } from '../../components/Form'
import { Ltr, Num } from '../../components/Numbers'
import { Template } from '../../components/Template'
import { BottomSheet } from '../../components/ui/BottomSheet'
import { Chip, ChipRow } from '../../components/ui/Chip'
import {
  getUnregisteredCounts,
  getUnregisteredGroups,
  reviewUnregistered,
  searchMedicines,
  type FoundMedicine,
  type UnregisteredCounts,
  type UnregisteredDecision,
  type UnregisteredGroup,
  type UnregisteredState,
} from '../../data'
import { useI18n } from '../../i18n/context'
import { proErrorMessage } from '../../pro/errors'
import { ProPage } from '../../pro/ProPage'

type Tab = UnregisteredState | 'all'
const TABS: Tab[] = ['pending', 'preparation', 'excluded', 'all']
const PAGE = 30

/**
 * Supervisor (046): the pharmacy products — items of the pharmacies' BGTE files that were not matched with confidence — grouped
 * across all pharmacies (by code, then by cleaned name), the most pharmacies first. They are visible to citizens already (047);
 * the decisions are link / preparation / exclude (and undo an exclusion), all journaled.
 */
export default function UnregisteredPage() {
  const { t } = useI18n()
  const tu = t.unreg
  const [tab, setTab] = useState<Tab>('pending')
  const [search, setSearch] = useState('')
  const [groups, setGroups] = useState<UnregisteredGroup[] | null>(null)
  const [total, setTotal] = useState(0)
  const [counts, setCounts] = useState<UnregisteredCounts | null>(null)
  const [error, setError] = useState<string | null>(null)
  const [open, setOpen] = useState<UnregisteredGroup | null>(null)
  const [reload, setReload] = useState(0)
  const [offset, setOffset] = useState(0)

  useEffect(() => setOffset(0), [tab, search])
  useEffect(() => {
    let active = true
    const timer = window.setTimeout(() => {
      Promise.all([getUnregisteredGroups(search, tab, 0, offset + PAGE), getUnregisteredCounts()])
        .then(([list, c]) => {
          if (!active) return
          setGroups(list.groups)
          setTotal(list.total)
          setCounts(c)
          setError(null)
        })
        .catch((e) => active && setError(proErrorMessage(e, t)))
    }, 250)
    return () => {
      active = false
      window.clearTimeout(timer)
    }
  }, [tab, search, reload, offset, t])

  const countOf = (k: Tab) =>
    !counts
      ? null
      : k === 'pending'
        ? counts.pending_groups
        : k === 'preparation'
          ? counts.preparation_products
          : k === 'excluded'
            ? counts.excluded_products
            : null

  return (
    <ProPage title={tu.title} subtitle={tu.text} icon={PackageX} back="/admin">
      <ChipRow label={tu.title}>
        {TABS.map((k) => (
          <Chip key={k} selected={tab === k} onClick={() => setTab(k)}>
            {tu[k]}
            {countOf(k) !== null ? ` (${countOf(k)})` : ''}
          </Chip>
        ))}
      </ChipRow>
      <TextField label={tu.search} value={search} onChange={(e) => setSearch(e.target.value)} dir="auto" />
      {error && <Alert kind="error">{error}</Alert>}
      {!groups ? (
        !error && (
          <p role="status" className="inline-flex items-center gap-2 text-slate">
            <LoaderCircle size={18} aria-hidden="true" className="motion-safe:animate-spin" />
            {t.common.loading}
          </p>
        )
      ) : groups.length === 0 ? (
        <p className="rounded-card bg-white p-4 text-slate">{tu.none}</p>
      ) : (
        <>
          <ul className="grid gap-3 lg:grid-cols-2">
            {groups.map((g) => (
              <li key={g.key}>
                <button
                  type="button"
                  onClick={() => setOpen(g)}
                  className="flex w-full flex-col gap-1 rounded-card bg-white p-4 text-start focus-visible:outline-2 focus-visible:outline-teal"
                >
                  <bdi className="font-bold">{g.label}</bdi>
                  <span className="flex flex-wrap items-center gap-x-3 text-xs text-slate">
                    {g.code && <Ltr>{g.code}</Ltr>}
                    <span>
                      <Template text={tu.pharmacies} values={{ n: <Num value={g.pharmacies} /> }} />
                    </span>
                    <span>
                      <Template text={tu.products} values={{ n: <Num value={g.products} /> }} />
                    </span>
                    {g.state !== 'pending' && <span className="font-semibold">{tu[g.state]}</span>}
                  </span>
                  {g.names.length > 1 && <bdi className="text-xs text-slate">{g.names.join(' · ')}</bdi>}
                </button>
              </li>
            ))}
          </ul>
          {groups.length < total && (
            <div>
              <Button type="button" variant="secondary" onClick={() => setOffset((n) => n + PAGE)}>
                {tu.more} (<Num value={total - groups.length} />)
              </Button>
            </div>
          )}
        </>
      )}
      <BottomSheet open={open !== null} onClose={() => setOpen(null)} title={tu.title}>
        {open && (
          <Decide
            group={open}
            // Read again as soon as the server answers: the sheet may be closed with Esc or a tap outside.
            onDecided={() => setReload((n) => n + 1)}
            onDone={() => setOpen(null)}
          />
        )}
      </BottomSheet>
    </ProPage>
  )
}

function Decide({ group, onDecided, onDone }: { group: UnregisteredGroup; onDecided: () => void; onDone: () => void }) {
  const { t } = useI18n()
  const tu = t.unreg
  const [mode, setMode] = useState<'link' | UnregisteredDecision | null>(null)
  const [query, setQuery] = useState(group.label)
  const [found, setFound] = useState<FoundMedicine[]>([])
  const [target, setTarget] = useState<FoundMedicine | null>(null)
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<string | null>(null)
  const [result, setResult] = useState<string | null>(null)
  const decidable = group.state === 'pending'
  const excluded = group.state === 'excluded'

  const find = useCallback((text: string) => {
    if (text.trim().length < 2) return setFound([])
    searchMedicines(text.trim(), 8)
      .then(setFound)
      .catch(() => setFound([]))
  }, [])
  useEffect(() => {
    if (mode !== 'link') return
    const timer = window.setTimeout(() => find(query), 250)
    return () => window.clearTimeout(timer)
  }, [mode, query, find])

  async function decide(decision: UnregisteredDecision, targetId?: string) {
    setBusy(true)
    setError(null)
    try {
      const r = await reviewUnregistered(group.key, decision, targetId)
      setResult(tu.done.replace('{products}', String(r.products)).replace('{pharmacies}', String(r.pharmacies)))
      onDecided()
    } catch (e) {
      setError(proErrorMessage(e, t))
      setBusy(false)
    }
  }

  if (result) {
    return (
      <div className="flex flex-col gap-3">
        <Alert kind="success">{result}</Alert>
        <div>
          <Button type="button" onClick={onDone}>
            {tu.close}
          </Button>
        </div>
      </div>
    )
  }

  return (
    <div className="flex flex-col gap-4">
      <div className="flex flex-col gap-1">
        <bdi className="text-lg font-bold">{group.label}</bdi>
        {group.code && (
          <p className="text-sm text-slate">
            {tu.code}: <Ltr>{group.code}</Ltr>
          </p>
        )}
        <p className="text-sm text-slate">
          <Template text={tu.pharmacies} values={{ n: <Num value={group.pharmacies} /> }} /> ·{' '}
          <Template text={tu.products} values={{ n: <Num value={group.products} /> }} />
        </p>
        {group.pharmacy_names.length > 0 && <bdi className="text-sm">{group.pharmacy_names.join(' · ')}</bdi>}
        {group.names.length > 1 && <bdi className="text-sm text-slate">{group.names.join(' · ')}</bdi>}
      </div>

      {error && <Alert kind="error">{error}</Alert>}

      {excluded ? (
        <div className="flex flex-col gap-3">
          <p className="rounded-card bg-mist p-3 text-sm">{tu.excludedText}</p>
          <div>
            <Button type="button" loading={busy} onClick={() => void decide('include')}>
              <Undo2 size={18} aria-hidden="true" /> {tu.include}
            </Button>
          </div>
        </div>
      ) : !decidable ? (
        <p className="rounded-card bg-mist p-3 text-sm">{tu[group.state]}</p>
      ) : mode === null ? (
        <div className="flex flex-col gap-2">
          <Button type="button" onClick={() => setMode('link')}>
            <Link2 size={18} aria-hidden="true" /> {tu.link}
          </Button>
          <Button type="button" variant="secondary" onClick={() => setMode('preparation')}>
            <Sparkles size={18} aria-hidden="true" /> {tu.asPreparation}
          </Button>
          <Button type="button" variant="secondary" onClick={() => setMode('excluded')}>
            <Ban size={18} aria-hidden="true" /> {tu.asExcluded}
          </Button>
        </div>
      ) : mode === 'link' ? (
        <section className="flex flex-col gap-3">
          <h3 className="font-semibold">{tu.linkTitle}</h3>
          <p className="text-sm text-slate">{tu.linkWarn}</p>
          {!target ? (
            <>
              <TextField label={tu.linkSearch} value={query} onChange={(e) => setQuery(e.target.value)} dir="auto" />
              <ul className="flex flex-col gap-1">
                {found.map((m) => (
                  <li key={m.id}>
                    <button
                      type="button"
                      onClick={() => setTarget(m)}
                      className="w-full rounded-control border border-edge bg-white px-3 py-2 text-start text-sm hover:border-teal"
                    >
                      <bdi className="font-medium">{[m.name, m.form].filter(Boolean).join(' · ')}</bdi>
                      {m.dci && <bdi className="text-slate"> · {m.dci}</bdi>}
                    </button>
                  </li>
                ))}
              </ul>
            </>
          ) : (
            <div className="flex flex-col gap-2">
              <bdi className="rounded-card bg-teal-soft p-3 font-medium">{[target.name, target.form].filter(Boolean).join(' · ')}</bdi>
              <div className="flex gap-2">
                <Button type="button" loading={busy} onClick={() => void decide('link', target.id)}>
                  {tu.confirm}
                </Button>
                <Button type="button" variant="secondary" disabled={busy} onClick={() => setTarget(null)}>
                  {tu.cancel}
                </Button>
              </div>
            </div>
          )}
          {!target && (
            <div>
              <Button type="button" variant="secondary" onClick={() => setMode(null)}>
                {tu.cancel}
              </Button>
            </div>
          )}
        </section>
      ) : (
        <section className="flex flex-col gap-3">
          <p className="text-sm">{mode === 'preparation' ? tu.preparationText : tu.excludedText}</p>
          <div className="flex gap-2">
            <Button type="button" loading={busy} onClick={() => void decide(mode as UnregisteredDecision)}>
              {tu.confirm}
            </Button>
            <Button type="button" variant="secondary" disabled={busy} onClick={() => setMode(null)}>
              {tu.cancel}
            </Button>
          </div>
        </section>
      )}
    </div>
  )
}
