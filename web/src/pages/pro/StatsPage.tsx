import { useState, type FormEvent, type ReactNode } from 'react'
import {
  Ban,
  BarChart3,
  CalendarCheck,
  CircleCheck,
  CircleX,
  Clock,
  Download,
  Info,
  LoaderCircle,
  Percent,
  TrendingUp,
  Trophy,
  Package,
  ReceiptText,
  TriangleAlert,
  Wallet,
  type LucideIcon,
} from 'lucide-react'
import { Link, Navigate, useSearchParams } from 'react-router'
import { Alert, Button, Form } from '../../components/Form'
import { DateText, Num, Price } from '../../components/Numbers'
import { Plural, Template } from '../../components/Template'
import { Chip, ChipRow } from '../../components/ui/Chip'
import {
  getPharmacySales,
  getPharmacyStats,
  subscribePharmacyReservations,
  subscribeStock,
  type PharmacyStats,
  type StatsMedicine,
} from '../../data'
import { useLiveQuery } from '../../hooks/useLiveQuery'
import { localeOf, useI18n } from '../../i18n/context'
import { addDays, dayCount, isDay, nouakchottToday } from '../../lib/days'
import { proErrorMessage } from '../../pro/errors'
import { downloadBlob } from '../../pro/import/template'
import { FormerBadge } from '../../pro/FormerBadge'
import { useFormerMembers } from '../../pro/formerMembers'
import { useMembership } from '../../pro/membership'
import { PurchaseStatsCard } from '../../pro/purchases/PurchaseStatsCard'
import { ProPage } from '../../pro/ProPage'
import { BarChart, type Bar } from '../../pro/stats/BarChart'
import { salesCsv } from '../../pro/stats/csv'
import { Delta } from '../../pro/stats/Delta'

type PeriodKind = 'today' | '7' | '30' | 'custom'
const PERIODS: PeriodKind[] = ['today', '7', '30', 'custom']
const MAX_DAYS = 366 // same as the server (027)

type Period = { kind: PeriodKind; from: string; to: string }

/** Period from the URL (?p=7, ?p=custom&from=…&to=…), so the back button and a reload keep it. */
function usePeriod(): [Period, (next: Period) => void] {
  const [params, setParams] = useSearchParams()
  const today = nouakchottToday()
  const kind = (PERIODS.find((p) => p === params.get('p')) ?? 'today') as PeriodKind
  let period: Period
  if (kind === 'custom') {
    const from = params.get('from')
    const to = params.get('to')
    period =
      isDay(from) && isDay(to) && from <= to && dayCount(from, to) <= MAX_DAYS
        ? { kind, from, to }
        : { kind, from: addDays(today, -6), to: today }
  } else {
    period = { kind, from: kind === 'today' ? today : addDays(today, -(Number(kind) - 1)), to: today }
  }
  const set = (next: Period) =>
    setParams(next.kind === 'today' ? {} : next.kind === 'custom' ? { p: 'custom', from: next.from, to: next.to } : { p: next.kind }, { replace: true })
  return [period, set]
}

function Section({ title, icon: Icon, action, children }: { title: string; icon: LucideIcon; action?: ReactNode; children: ReactNode }) {
  return (
    <section className="flex min-w-0 flex-col gap-3 rounded-card bg-white p-4">
      <div className="flex flex-wrap items-center justify-between gap-2">
        <h2 className="flex items-center gap-2 text-base font-bold">
          <Icon size={18} aria-hidden="true" className="text-teal-dark" />
          {title}
        </h2>
        {action}
      </div>
      {children}
    </section>
  )
}

/** Big number. `delta`: arrow against the previous period. */
function Figure({ icon: Icon, label, value, delta, tone = 'plain' }: { icon: LucideIcon; label: string; value: ReactNode; delta?: ReactNode; tone?: 'plain' | 'dark' }) {
  const dark = tone === 'dark'
  return (
    <div className={`flex min-w-0 flex-col gap-1 rounded-[20px] p-4 ${dark ? 'bg-navy text-white' : 'bg-white'}`}>
      <span className={`flex items-center gap-1.5 text-xs ${dark ? 'text-on-navy-muted' : 'text-slate'}`}>
        <Icon size={15} aria-hidden="true" className={dark ? 'text-lime' : 'text-teal-dark'} />
        {label}
      </span>
      <span className="font-display text-[24px] leading-tight font-extrabold break-words lg:text-[30px]">{value}</span>
      {delta}
    </div>
  )
}

/** Big amount: the number large, the currency small (« 63,525 » fits a 390 px phone). */
function Amount({ value }: { value: number }) {
  const { t } = useI18n()
  return (
    <span className="whitespace-nowrap">
      <Num value={value} options={{ maximumFractionDigits: 2 }} /> <span className="text-sm font-bold">{t.units.currency}</span>
    </span>
  )
}

function CustomPeriod({ period, onApply }: { period: Period; onApply: (from: string, to: string) => void }) {
  const { t } = useI18n()
  const today = nouakchottToday()
  const [from, setFrom] = useState(period.from)
  const [to, setTo] = useState(period.to)
  const valid = isDay(from) && isDay(to) && from <= to && dayCount(from, to) <= MAX_DAYS
  const submit = (event: FormEvent) => {
    event.preventDefault()
    if (valid) onApply(from, to)
  }
  const input =
    'h-11 rounded-control border border-edge bg-white px-3 text-navy focus-visible:border-navy focus-visible:outline-2 focus-visible:outline-offset-0 focus-visible:outline-navy'
  return (
    <Form onSubmit={submit} className="flex flex-wrap items-end gap-3 rounded-card bg-white p-4">
      <label className="flex flex-col gap-1.5 text-sm font-medium">
        {t.stats.from}
        <input type="date" dir="ltr" required className={input} value={from} max={today} onChange={(e) => setFrom(e.target.value)} />
      </label>
      <label className="flex flex-col gap-1.5 text-sm font-medium">
        {t.stats.to}
        <input type="date" dir="ltr" required className={input} value={to} max={today} onChange={(e) => setTo(e.target.value)} />
      </label>
      <Button type="submit" disabled={!valid}>
        {t.stats.show}
      </Button>
      {!valid && isDay(from) && isDay(to) && <p className="basis-full text-sm text-danger">{t.stats.periodInvalid}</p>}
    </Form>
  )
}

function TopList({ list, by }: { list: StatsMedicine[]; by: 'boxes' | 'revenue' }) {
  const { t } = useI18n()
  const max = Math.max(1, ...list.map((m) => (by === 'boxes' ? m.boxes : m.revenue)))
  if (list.length === 0) return <p className="text-sm text-slate">{by === 'revenue' ? t.stats.noRevenue : t.stats.noSales}</p>
  return (
    <ol className="flex flex-col gap-2.5">
      {list.map((m) => {
        const value = by === 'boxes' ? m.boxes : m.revenue
        return (
          <li key={m.medicine_id} className="flex flex-col gap-1">
            <div className="flex items-baseline justify-between gap-3 text-sm">
              <span className="flex min-w-0 items-baseline gap-2">
                <span className="w-5 shrink-0 text-xs font-bold text-slate tabular-nums">
                  <Num value={m.rank} />
                </span>
                <bdi dir="ltr" className="min-w-0 truncate font-medium">
                  {m.name}
                  {m.form && <span className="font-normal text-slate"> · {m.form}</span>}
                </bdi>
              </span>
              <span className="shrink-0 text-end">
                <span className="font-semibold">{by === 'boxes' ? <Plural n={m.boxes} forms={t.stats.boxesCount} /> : <Price value={m.revenue} />}</span>
                <span className="block text-xs text-slate">{by === 'boxes' ? m.revenue > 0 && <Price value={m.revenue} /> : <Plural n={m.boxes} forms={t.stats.boxesCount} />}</span>
              </span>
            </div>
            <div className="h-1.5 overflow-hidden rounded-full bg-mist" aria-hidden="true">
              <div className="h-full rounded-full bg-teal-dark" style={{ width: `${(value / max) * 100}%` }} />
            </div>
          </li>
        )
      })}
    </ol>
  )
}

function Report({ stats, pharmacyId, period }: { stats: PharmacyStats; pharmacyId: string; period: Period }) {
  const former = useFormerMembers(pharmacyId)
  const { t, lang } = useI18n()
  const ts = t.stats
  const [metric, setMetric] = useState<'revenue' | 'boxes'>('revenue')
  const [topBy, setTopBy] = useState<'boxes' | 'revenue'>('boxes')
  const { totals, previous, reservations: r, stock } = stats
  const single = stats.period.days === 1
  const against = single && period.kind === 'today' ? ts.againstYesterday : ts.againstPrevious
  const shortDay = new Intl.DateTimeFormat(lang === 'ar' ? 'ar-MR-u-nu-latn' : localeOf(lang), { day: 'numeric', month: 'short', timeZone: 'UTC' })
  const dayLabel = (day: string) => shortDay.format(new Date(`${day}T00:00:00Z`))
  const valueText = (b: { revenue: number; boxes: number }) =>
    metric === 'revenue' ? <Price value={b.revenue} /> : <Plural n={b.boxes} forms={ts.boxesCount} />

  const dayBars: Bar[] = stats.by_day.map((d) => ({
    key: d.day,
    value: metric === 'revenue' ? d.revenue : d.boxes,
    tick: dayLabel(d.day),
    label: <DateText day={d.day} />,
    valueText: valueText(d),
  }))
  const hourBars: Bar[] = stats.by_hour.map((h) => ({
    key: String(h.hour),
    value: metric === 'revenue' ? h.revenue : h.boxes,
    tick: `${String(h.hour).padStart(2, '0')}`,
    label: `${String(h.hour).padStart(2, '0')}:00 – ${String(h.hour).padStart(2, '0')}:59`,
    valueText: valueText(h),
  }))
  const metricChips = (
    <ChipRow label={ts.metricLabel}>
      <Chip selected={metric === 'revenue'} onClick={() => setMetric('revenue')}>
        {ts.revenue}
      </Chip>
      <Chip selected={metric === 'boxes'} onClick={() => setMetric('boxes')}>
        {ts.boxes}
      </Chip>
    </ChipRow>
  )

  return (
    <>
      <section aria-label={ts.figures} className="grid grid-cols-2 gap-2.5 lg:grid-cols-4">
        <Figure icon={Wallet} tone="dark" label={ts.revenue} value={<Amount value={totals.revenue} />} delta={<Delta now={totals.revenue} before={previous.revenue} against={against} tone="dark" />} />
        <Figure icon={ReceiptText} label={ts.sales} value={<Num value={totals.sales} />} delta={<Delta now={totals.sales} before={previous.sales} against={against} />} />
        <Figure icon={Package} label={ts.boxes} value={<Num value={totals.boxes} />} delta={<Delta now={totals.boxes} before={previous.boxes} against={against} />} />
        <Figure
          icon={CalendarCheck}
          label={ts.collected}
          value={<Num value={r.collected} />}
          delta={
            <span className="text-xs text-slate">
              <Template text={ts.ofReservations} values={{ n: <Num value={r.total} /> }} />
            </span>
          }
        />
      </section>
      {!!stats.returns?.count && (
        <p className="flex flex-wrap items-center justify-between gap-2 rounded-card bg-warn-soft p-3 text-sm font-semibold">
          <span>
            {t.returns.total} · <Plural n={stats.returns.boxes} forms={ts.boxesCount} />
          </span>
          <span className="text-base font-extrabold">
            <Price value={-stats.returns.amount} />
          </span>
        </p>
      )}

      {stats.profit && (
        <>
          <section aria-label={ts.profitTitle} className="grid grid-cols-2 gap-2.5 lg:grid-cols-3">
            <Figure icon={TrendingUp} tone="dark" label={ts.profit} value={<Amount value={stats.profit.profit} />} />
            <Figure
              icon={Percent}
              label={ts.margin}
              value={
                stats.profit.margin_pct === null ? (
                  '—'
                ) : (
                  <span dir="ltr">
                    <Num value={stats.profit.margin_pct} options={{ maximumFractionDigits: 1 }} />%
                  </span>
                )
              }
            />
            <Figure
              icon={Trophy}
              label={ts.mostProfitable}
              value={stats.top_by_profit?.[0] ? <bdi className="text-lg">{stats.top_by_profit[0].name}</bdi> : '—'}
              delta={stats.top_by_profit?.[0] ? <span className="text-xs text-slate"><Price value={stats.top_by_profit[0].profit} /></span> : undefined}
            />
          </section>
          {stats.profit.uncosted_sales > 0 && (
            <p className="flex items-start gap-2 text-xs text-slate">
              <Info size={14} aria-hidden="true" className="mt-0.5 shrink-0" />
              <span>
                <Template text={ts.uncostedNote} values={{ sales: <Plural n={stats.profit.uncosted_sales} forms={ts.salesCount} /> }} />
              </span>
            </p>
          )}
        </>
      )}

      {totals.unpriced_sales > 0 && (
        <p className="flex items-start gap-2 text-xs text-slate">
          <Info size={14} aria-hidden="true" className="mt-0.5 shrink-0" />
          <span>
            <Template text={ts.unpricedNote} values={{ sales: <Plural n={totals.unpriced_sales} forms={ts.salesCount} /> }} />
          </span>
        </p>
      )}

      <div className="grid gap-4 lg:grid-cols-[minmax(0,3fr)_minmax(0,2fr)] lg:items-start">
        <div className="flex min-w-0 flex-col gap-4">
          {!single && (
            <Section title={ts.byDay} icon={BarChart3} action={metricChips}>
              <BarChart bars={dayBars} caption={`${ts.byDay} · ${metric === 'revenue' ? ts.revenue : ts.boxes}`} tickEvery={Math.max(1, Math.ceil(dayBars.length / 4))} />
            </Section>
          )}
          <Section title={ts.byHour} icon={Clock} action={single ? metricChips : undefined}>
            <BarChart bars={hourBars} caption={`${ts.byHour} · ${metric === 'revenue' ? ts.revenue : ts.boxes}`} tickEvery={6} height={single ? 150 : 110} />
          </Section>
          <Section
            title={ts.topTitle}
            icon={ReceiptText}
            action={
              <ChipRow label={ts.topLabel}>
                <Chip selected={topBy === 'boxes'} onClick={() => setTopBy('boxes')}>
                  {ts.byBoxes}
                </Chip>
                <Chip selected={topBy === 'revenue'} onClick={() => setTopBy('revenue')}>
                  {ts.byRevenue}
                </Chip>
              </ChipRow>
            }
          >
            <TopList list={topBy === 'boxes' ? stats.top_by_boxes : stats.top_by_revenue} by={topBy} />
          </Section>
        </div>

        <div className="flex min-w-0 flex-col gap-4">
          <Section title={ts.stockTitle} icon={TriangleAlert}>
            <div className="flex flex-wrap gap-2">
              <Link to="/pro/stock?filter=out" className="inline-flex min-h-11 items-center gap-1.5 rounded-control bg-danger-soft px-3 text-sm font-semibold text-danger hover:ring-2 hover:ring-danger">
                <CircleX size={16} aria-hidden="true" />
                {ts.stockOut} <Num value={stock.out} />
              </Link>
              <Link to="/pro/stock?filter=low" className="inline-flex min-h-11 items-center gap-1.5 rounded-control bg-warn-soft px-3 text-sm font-semibold text-warn-ink hover:ring-2 hover:ring-warn-ink">
                <TriangleAlert size={16} aria-hidden="true" />
                {ts.stockLow} <Num value={stock.low} />
              </Link>
            </div>
            {stock.items.length === 0 ? (
              <p className="flex items-center gap-2 text-sm text-slate">
                <CircleCheck size={16} aria-hidden="true" className="text-teal-dark" />
                {ts.stockOk}
              </p>
            ) : (
              <ul className="flex flex-col divide-y divide-edge text-sm">
                {stock.items.map((i) => (
                  <li key={i.medicine_id} className="flex items-center justify-between gap-3 py-2">
                    <bdi dir="ltr" className="min-w-0 truncate">
                      {i.name}
                      {i.form && <span className="text-slate"> · {i.form}</span>}
                    </bdi>
                    {i.quantity === 0 ? (
                      <span className="inline-flex shrink-0 items-center gap-1 text-xs font-semibold text-danger">
                        <CircleX size={14} aria-hidden="true" />
                        {ts.stockOut}
                      </span>
                    ) : (
                      <span className="inline-flex shrink-0 items-center gap-1 text-xs font-semibold text-warn-ink">
                        <TriangleAlert size={14} aria-hidden="true" />
                        <Plural n={i.quantity} forms={ts.boxesLeft} />
                      </span>
                    )}
                  </li>
                ))}
              </ul>
            )}
            {stock.unpriced > 0 && (
              <Link to="/pro/stock?filter=noprice" className="inline-flex min-h-11 items-center gap-2 self-start text-sm font-semibold text-warn-ink underline underline-offset-2">
                <TriangleAlert size={16} aria-hidden="true" />
                <Plural n={stock.unpriced} forms={t.pro.stock.missingPrices} />
                {' · '}
                {t.pro.stock.completePrices}
              </Link>
            )}
          </Section>

          <Section title={ts.reservationsTitle} icon={CalendarCheck}>
            <dl className="grid grid-cols-2 gap-2">
              {(
                [
                  ['collected', CircleCheck, 'text-teal-dark'],
                  ['cancelled', CircleX, 'text-slate'],
                  ['expired', Clock, 'text-warn-ink'],
                  ['rejected', Ban, 'text-danger'],
                ] as const
              ).map(([key, Icon, color]) => (
                <div key={key} className="flex flex-col gap-0.5 rounded-control bg-mist p-3">
                  <dt className={`flex items-center gap-1.5 text-xs font-semibold ${color}`}>
                    <Icon size={14} aria-hidden="true" />
                    {ts.reservation[key]}
                  </dt>
                  <dd className="font-display text-xl font-extrabold">
                    <Num value={r[key]} />
                  </dd>
                </div>
              ))}
            </dl>
          </Section>

          <Section title={ts.membersTitle} icon={ReceiptText}>
            {stats.by_member.length === 0 ? (
              <p className="text-sm text-slate">{ts.noSales}</p>
            ) : (
              <ul className="flex flex-col divide-y divide-edge text-sm">
                {stats.by_member.map((m) => (
                  <li key={m.user_id ?? 'unknown'} className="flex items-center justify-between gap-3 py-2">
                    <span className="min-w-0">
                      <span className="flex min-w-0 items-center gap-2">
                        <bdi className="block truncate font-medium">{m.name ?? ts.unknownMember}</bdi>
                        {m.user_id && former.has(m.user_id) && <FormerBadge />}
                      </span>
                      <span className="text-xs text-slate">
                        <Plural n={m.sales} forms={ts.salesCount} /> · <Plural n={m.boxes} forms={ts.boxesCount} />
                      </span>
                    </span>
                    <span className="shrink-0 font-semibold">
                      <Price value={m.revenue} />
                    </span>
                  </li>
                ))}
              </ul>
            )}
          </Section>
        </div>
      </div>

      <ExportButton pharmacyId={pharmacyId} period={period} />
      <p className="flex items-start gap-2 pb-4 text-xs text-slate">
        <Info size={14} aria-hidden="true" className="mt-0.5 shrink-0" />
        <span>
          <Template text={ts.recordedSince} values={{ date: <DateText day={stats.recorded_since.slice(0, 10)} /> }} />
        </span>
      </p>
    </>
  )
}

function ExportButton({ pharmacyId, period }: { pharmacyId: string; period: Period }) {
  const { t } = useI18n()
  const ts = t.stats
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<string | null>(null)
  const exportCsv = async () => {
    setBusy(true)
    setError(null)
    try {
      const rows = await getPharmacySales(pharmacyId, period.from, period.to)
      const blob = salesCsv(rows, ts.csvHeaders, { sale: ts.csvSale, reservation: ts.csvReservation, return: ts.csvReturn }, ts.csvNoPrice)
      downloadBlob(blob, `dawai-ventes-${period.from}_${period.to}.csv`)
    } catch (e) {
      setError(proErrorMessage(e, t))
    } finally {
      setBusy(false)
    }
  }
  return (
    <div className="flex flex-col gap-2">
      <Button type="button" variant="secondary" loading={busy} loadingLabel={ts.exporting} className="self-start" onClick={() => void exportCsv()}>
        <Download size={18} aria-hidden="true" />
        {ts.exportCsv}
      </Button>
      {error && <Alert kind="error">{error}</Alert>}
    </div>
  )
}

function Stats({ pharmacyId }: { pharmacyId: string }) {
  const { t } = useI18n()
  const ts = t.stats
  const [period, setPeriod] = usePeriod()
  const today = nouakchottToday()
  const q = useLiveQuery(
    `stats-${pharmacyId}-${period.from}-${period.to}`,
    () => getPharmacyStats(pharmacyId, period.from, period.to),
    // A sale changes the stock; a reservation changes its status.
    (cb) => {
      const a = subscribeStock(pharmacyId, cb)
      const b = subscribePharmacyReservations(pharmacyId, cb)
      return () => {
        a()
        b()
      }
    },
  )
  const choose = (kind: PeriodKind) =>
    setPeriod(kind === 'custom' ? { kind, from: period.from, to: period.to } : { kind, from: today, to: today })

  return (
    <>
      <ChipRow label={ts.periodLabel}>
        {PERIODS.map((p) => (
          <Chip key={p} selected={period.kind === p} onClick={() => choose(p)}>
            {ts.periods[p]}
          </Chip>
        ))}
      </ChipRow>
      {period.kind === 'custom' && <CustomPeriod key={`${period.from}-${period.to}`} period={period} onApply={(from, to) => setPeriod({ kind: 'custom', from, to })} />}
      {period.kind !== 'today' && (
        <p className="text-sm text-slate">
          <DateText day={period.from} /> – <DateText day={period.to} />
        </p>
      )}

      {q.state === 'loading' ? (
        <p className="flex items-center gap-2 text-slate">
          <LoaderCircle size={18} aria-hidden="true" className="motion-safe:animate-spin" />
          {t.common.loading}
        </p>
      ) : q.state === 'error' ? (
        <Alert kind="error">
          {ts.loadError}{' '}
          <button type="button" className="font-semibold underline" onClick={() => void q.reload()}>
            {ts.retry}
          </button>
        </Alert>
      ) : (
        <Report stats={q.data} pharmacyId={pharmacyId} period={period} />
      )}
      <PurchaseStatsCard pharmacyId={pharmacyId} from={period.from} to={period.to} />
    </>
  )
}

/** /pro/stats — sales statistics, owner only (027). Code-split. */
export default function StatsPage() {
  const { t } = useI18n()
  const { membership, loading } = useMembership()
  if (loading) return null
  if (!membership || membership.status !== 'active' || membership.role === 'worker') return <Navigate to="/pro" replace />
  return (
    <ProPage title={t.stats.title} subtitle={<bdi>{membership.pharmacy.name}</bdi>} icon={BarChart3} back="/pro" trail={[{ label: t.proNav.home, to: '/pro' }]}>
      <Stats pharmacyId={membership.pharmacy_id} />
    </ProPage>
  )
}
