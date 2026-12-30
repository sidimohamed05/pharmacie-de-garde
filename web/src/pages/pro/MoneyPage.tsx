import { ArrowLeftRight, ChevronDown, FileSpreadsheet, LoaderCircle, RefreshCw, TriangleAlert, Truck, UsersRound } from 'lucide-react'
import { useCallback, useEffect, useState } from 'react'
import { Link, Navigate, useSearchParams } from 'react-router'
import { Alert, Button } from '../../components/Form'
import { DateText, Money, Num } from '../../components/Numbers'
import { Template } from '../../components/Template'
import { Chip, ChipRow } from '../../components/ui/Chip'
import {
  getCustomers,
  getPartyMoves,
  getPartySummary,
  getSuppliers,
  isManagerRole,
  MOVE_KINDS,
  type MoveFilter,
  type MoveKind,
  type PartyMove,
  type PartySide,
  type PartySummary,
} from '../../data'
import { useI18n } from '../../i18n/context'
import { isDay } from '../../lib/days'
import { buildWorkbook, type Cell } from '../../lib/xlsx'
import { proErrorMessage } from '../../pro/errors'
import { downloadBlob } from '../../pro/import/template'
import { useMembership, type Membership } from '../../pro/membership'
import { Balances } from '../../pro/parties/Balances'
import { FinanceTabs } from '../../pro/FinanceTabs'
import { ProPage } from '../../pro/ProPage'
import { useMethods } from '../../pro/sales/methods'

const PAGE = 50
const EXPORT_MAX = 5000
const link = 'inline-flex min-h-11 items-center gap-2 rounded-control border border-edge bg-white px-3 text-sm font-bold hover:bg-mist'
const field = 'h-11 w-full min-w-0 rounded-control border border-edge bg-white px-2 text-navy'

/** /pro/money — every movement of money with suppliers and customers (owner, co-owner, viewer). */
export default function MoneyPage() {
  const { t } = useI18n()
  const { membership, loading } = useMembership()
  if (loading) return null
  if (!membership || membership.status !== 'active' || membership.role === 'worker') return <Navigate to="/pro" replace />
  return (
    <ProPage title={t.proNav.debts} subtitle={<bdi>{membership.pharmacy.name}</bdi>} icon={ArrowLeftRight} back="/pro">
      <FinanceTabs />
      <Tabs key={membership.pharmacy_id} pharmacyId={membership.pharmacy_id} role={membership.role} />
    </ProPage>
  )
}

/** What each party owes (first), or the movements. The tab is in the address, like the filters. */
function Tabs({ pharmacyId, role }: { pharmacyId: string; role: Membership['role'] }) {
  const { t } = useI18n()
  const [params, setParams] = useSearchParams()
  const balances = params.get('view') !== 'moves'
  const open = (view: 'moves' | 'balances') => {
    const next = new URLSearchParams(params)
    if (view === 'moves') next.set('view', view)
    else next.delete('view')
    setParams(next, { replace: true })
  }
  return (
    <div className="contents">
      <ChipRow label={t.parties.money}>
        <Chip selected={balances} onClick={() => open('balances')}>
          {t.parties.balances.tab}
        </Chip>
        <Chip selected={!balances} onClick={() => open('moves')}>
          {t.parties.balances.movesTab}
        </Chip>
      </ChipRow>
      {balances ? (
        <Balances pharmacyId={pharmacyId} manager={isManagerRole(role)} readOnly={role === 'viewer'} />
      ) : (
        <Journal pharmacyId={pharmacyId} manager={isManagerRole(role)} />
      )}
    </div>
  )
}

/** The filters live in the address: « back » and a reload keep them. */
function useFilter(): [MoveFilter, (change: Partial<MoveFilter>) => void] {
  const [params, setParams] = useSearchParams()
  const side = params.get('side')
  const filter: MoveFilter = {
    from: isDay(params.get('from')) ? params.get('from') : null,
    to: isDay(params.get('to')) ? params.get('to') : null,
    kind: MOVE_KINDS.find((k) => k === params.get('kind')) ?? null,
    side: side === 'supplier' || side === 'customer' ? side : null,
    partyId: params.get('party'),
  }
  const set = (change: Partial<MoveFilter>) => {
    const next = { ...filter, ...change }
    const out = new URLSearchParams({ view: 'moves' })
    if (next.from) out.set('from', next.from)
    if (next.to) out.set('to', next.to)
    if (next.kind) out.set('kind', next.kind)
    if (next.side) out.set('side', next.side)
    if (next.partyId) out.set('party', next.partyId)
    setParams(out, { replace: true })
  }
  return [filter, set]
}

function Tile({ label, value, tone }: { label: string; value: number; tone: string }) {
  return (
    <div className="flex flex-1 basis-44 flex-col gap-1">
      <dt className="text-sm text-on-navy-muted">{label}</dt>
      <dd className={`font-display text-2xl font-extrabold ${tone}`}>
        <Money value={value} />
      </dd>
    </div>
  )
}

function Journal({ pharmacyId, manager }: { pharmacyId: string; manager: boolean }) {
  const { t, dir } = useI18n()
  const tj = t.parties.journal
  const { name: methodName } = useMethods(pharmacyId)
  const [filter, setFilter] = useFilter()
  const [summary, setSummary] = useState<PartySummary | null>(null)
  const [parties, setParties] = useState<{ id: string; name: string; side: PartySide }[]>([])
  const [data, setData] = useState<{ total_count: number; rows: PartyMove[] } | null>(null)
  const [more, setMore] = useState(false)
  const [error, setError] = useState<string | null>(null)
  const { from, to, kind, side, partyId } = filter

  useEffect(() => {
    let live = true
    getPartySummary(pharmacyId)
      .then((s) => live && setSummary(s))
      .catch((e) => live && setError(proErrorMessage(e, t)))
    Promise.all([getSuppliers(pharmacyId), getCustomers(pharmacyId)])
      .then(([suppliers, customers]) => {
        if (!live) return
        setParties([
          ...suppliers.map((s) => ({ id: s.id, name: s.name, side: 'supplier' as const })),
          ...customers.map((c) => ({ id: c.id, name: c.name, side: 'customer' as const })),
        ])
      })
      .catch(() => undefined) // the party filter is only missing
    return () => {
      live = false
    }
  }, [pharmacyId, t])

  useEffect(() => {
    let live = true
    setData(null)
    setError(null)
    getPartyMoves(pharmacyId, { from, to, kind, side, partyId }, PAGE)
      .then((d) => live && setData(d))
      .catch((e) => live && setError(proErrorMessage(e, t)))
    return () => {
      live = false
    }
  }, [pharmacyId, from, to, kind, side, partyId, t])

  const showMore = useCallback(async () => {
    if (!data) return
    setMore(true)
    try {
      const next = await getPartyMoves(pharmacyId, { from, to, kind, side, partyId }, PAGE, data.rows.length)
      setData({ total_count: next.total_count, rows: [...data.rows, ...next.rows] })
    } catch (e) {
      setError(proErrorMessage(e, t))
    }
    setMore(false)
  }, [data, pharmacyId, from, to, kind, side, partyId, t])

  const methodLabel = (m: PartyMove) =>
    m.settle_reason ? `${t.noCash.label} · ${t.noCash.settleReasons[m.settle_reason]}` : m.method ? methodName(m.method) : null
  const kindName = (m: PartyMove) => (m.source === 'gti' ? `${tj.kinds.invoice} · ${t.parties.fromGti}` : m.kind === 'return' && m.side === 'customer' ? t.returns.customerReturn : tj.kinds[m.kind])

  const exportExcel = async () => {
    try {
      const all = await getPartyMoves(pharmacyId, filter, EXPORT_MAX)
      const blob = await buildWorkbook([
        {
          name: t.parties.money,
          rightToLeft: dir === 'rtl',
          headers: [tj.date, tj.party, tj.kind, `${tj.amount} (${t.units.currency})`, tj.method, tj.by, tj.ref, tj.reference, tj.due, tj.details],
          textColumns: [6, 7],
          rows: all.rows.map((m): Cell[] => [
            m.day,
            m.party,
            kindName(m),
            m.amount,
            methodLabel(m),
            m.by,
            m.ref,
            m.reference,
            m.due_date,
            [m.details, m.note, m.counted ? null : t.parties.forRecord].filter(Boolean).join(' · ') || null,
          ]),
        },
      ])
      downloadBlob(blob, 'dawai-money.xlsx')
    } catch (e) {
      setError(proErrorMessage(e, t))
    }
  }

  const shownParties = parties.filter((p) => !side || p.side === side)

  return (
    <div className="fields-clear contents">
      {summary && (
        <section className="rounded-card bg-navy p-4 text-white">
          <dl className="flex flex-wrap gap-4">
            <Tile label={t.parties.summary.weOwe} value={summary.owed_suppliers} tone="text-white" />
            <Tile label={t.parties.summary.theyOwe} value={summary.owed_by_customers} tone="text-lime" />
            <Tile label={t.parties.summary.dueSoon} value={summary.due_soon} tone="text-white" />
          </dl>
        </section>
      )}
      {!!summary?.missing_opening && (
        <p role="alert" className="flex items-start gap-2 rounded-card bg-warn-soft p-3 text-sm font-semibold">
          <TriangleAlert size={18} aria-hidden="true" className="mt-0.5 shrink-0 text-warn-ink" />
          <span>
            <Template text={t.parties.summary.missing} values={{ n: <Num value={summary.missing_opening} /> }} />
          </span>
        </p>
      )}
      <div className="flex flex-wrap gap-2">
        {manager && (
          <Link to="/pro/money/import" className="inline-flex min-h-11 items-center gap-2 rounded-control bg-navy px-4 text-sm font-bold text-white hover:bg-navy-deep">
            <RefreshCw size={18} aria-hidden="true" />
            {t.parties.gti.button}
          </Link>
        )}
        <Link to="/pro/suppliers" className={link}>
          <Truck size={16} aria-hidden="true" />
          {tj.suppliers}
        </Link>
        <Link to="/pro/customers" className={link}>
          <UsersRound size={16} aria-hidden="true" />
          {t.parties.customers}
        </Link>
      </div>

      <section className="flex flex-col gap-2 rounded-card border border-edge bg-white p-3">
        <ChipRow label={tj.party}>
          {([null, 'supplier', 'customer'] as const).map((s) => (
            <Chip key={s ?? 'all'} selected={side === s} onClick={() => setFilter({ side: s, partyId: null })}>
              {s === null ? tj.allSides : s === 'supplier' ? tj.suppliers : tj.customersSide}
            </Chip>
          ))}
        </ChipRow>
        <div className="grid grid-cols-2 gap-2 lg:grid-cols-4">
          <label className="flex min-w-0 flex-col gap-1 text-xs font-semibold">
            {tj.kind}
            <select className={field} value={kind ?? ''} onChange={(e) => setFilter({ kind: (e.target.value || null) as MoveKind | null })}>
              <option value="">{tj.allKinds}</option>
              {MOVE_KINDS.map((k) => (
                <option key={k} value={k}>
                  {tj.kinds[k]}
                </option>
              ))}
            </select>
          </label>
          <label className="flex min-w-0 flex-col gap-1 text-xs font-semibold">
            {tj.party}
            <select className={field} value={partyId ?? ''} onChange={(e) => setFilter({ partyId: e.target.value || null })}>
              <option value="">{tj.allParties}</option>
              {shownParties.map((p) => (
                <option key={p.id} value={p.id}>
                  {p.name}
                </option>
              ))}
            </select>
          </label>
          <label className="flex min-w-0 flex-col gap-1 text-xs font-semibold">
            {tj.from}
            <input type="date" className={field} value={from ?? ''} onChange={(e) => setFilter({ from: e.target.value || null })} />
          </label>
          <label className="flex min-w-0 flex-col gap-1 text-xs font-semibold">
            {tj.to}
            <input type="date" className={field} value={to ?? ''} onChange={(e) => setFilter({ to: e.target.value || null })} />
          </label>
        </div>
      </section>

      {error && <Alert kind="error">{error}</Alert>}
      {!data ? (
        !error && (
          <p role="status" className="inline-flex items-center gap-2 text-slate">
            <LoaderCircle size={18} aria-hidden="true" className="motion-safe:animate-spin" />
            {t.common.loading}
          </p>
        )
      ) : (
        <>
          <div className="flex flex-wrap items-center justify-between gap-2">
            <p className="text-sm text-slate">
              {tj.count}: <Num value={data.total_count} />
            </p>
            {data.total_count > 0 && (
              <Button type="button" variant="secondary" onClick={() => void exportExcel()}>
                <FileSpreadsheet size={18} aria-hidden="true" />
                {tj.export}
              </Button>
            )}
          </div>
          {data.rows.length === 0 ? (
            <p className="rounded-card border border-dashed border-edge bg-white p-4 text-slate">{tj.empty}</p>
          ) : (
            <ul className="flex flex-col gap-1.5">
              {data.rows.map((m) => (
                <li key={m.key}>
                  <Movement m={m} kind={kindName(m)} method={methodLabel(m)} />
                </li>
              ))}
            </ul>
          )}
          {data.rows.length < data.total_count && (
            <Button type="button" variant="secondary" loading={more} onClick={() => void showMore()} className="mb-4 self-center">
              {tj.more}
            </Button>
          )}
        </>
      )}
    </div>
  )
}

/** One short line; a press opens everything about it. */
function Movement({ m, kind, method }: { m: PartyMove; kind: string; method: string | null }) {
  const { t } = useI18n()
  const tj = t.parties.journal
  const statement = m.side === 'supplier' ? `/pro/suppliers/${m.party_id}` : `/pro/customers/${m.party_id}`
  const rows: [string, React.ReactNode][] = [
    [tj.ref, m.ref && <bdi dir="ltr">{m.ref}</bdi>],
    [tj.reference, m.reference && <bdi dir="ltr">{m.reference}</bdi>],
    [tj.due, m.due_date && <DateText day={m.due_date} />],
    [tj.method, method],
    [tj.by, m.by && <bdi>{m.by}</bdi>],
    [tj.details, m.details && <bdi>{m.details}</bdi>],
    [t.parties.note, m.note && <bdi>{m.note}</bdi>],
  ]
  return (
    <details className={`group rounded-control border border-edge ${m.counted ? 'bg-white' : 'bg-mist text-slate'}`}>
      <summary className="flex min-h-14 cursor-pointer list-none items-center gap-2 px-3 py-2 [&::-webkit-details-marker]:hidden">
        <span className="min-w-0 flex-1">
          <span className="flex items-baseline justify-between gap-2">
            <bdi className="truncate font-bold">{m.party}</bdi>
            <span className="shrink-0 font-extrabold">
              <Money value={m.amount} />
            </span>
          </span>
          <span className="block truncate text-xs text-slate">
            <DateText day={m.day} /> · {kind}
            {method && ` · ${method}`}
            {m.by && (
              <>
                {' · '}
                <bdi>{m.by}</bdi>
              </>
            )}
          </span>
        </span>
        <ChevronDown size={18} aria-hidden="true" className="shrink-0 text-slate transition-transform group-open:rotate-180" />
      </summary>
      <div className="flex flex-col gap-1 border-t border-edge px-3 py-2 text-sm">
        {!m.counted && <p className="font-semibold">{t.parties.forRecord}</p>}
        {rows.map(
          ([label, value]) =>
            value && (
              <p key={label} className="break-words">
                <span className="text-slate">{label}: </span>
                {value}
              </p>
            ),
        )}
        <div className="mt-1 flex flex-wrap gap-2">
          {m.invoice_id && (
            <Link to={`/pro/purchases/${m.invoice_id}`} className={link}>
              {tj.openInvoice}
            </Link>
          )}
          <Link to={statement} className={link}>
            {tj.openStatement}
          </Link>
        </div>
      </div>
    </details>
  )
}
