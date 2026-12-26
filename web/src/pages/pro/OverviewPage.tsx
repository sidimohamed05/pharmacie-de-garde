import { Building2, CircleCheck, CircleX, Download, Lock, LoaderCircle, Plus, Trophy } from 'lucide-react'
import { useState } from 'react'
import { Link, useNavigate } from 'react-router'
import { useAccountKind } from '../../auth/useAccountKind'
import { useMyViewerLinks } from '../../pro/viewerLinks'
import { Alert, Button } from '../../components/Form'
import { DateText, Num, Price } from '../../components/Numbers'
import { Template } from '../../components/Template'
import { Chip, ChipRow } from '../../components/ui/Chip'
import { getGroupSummary, type GroupRow, isManagerRole } from '../../data'
import { useLiveQuery } from '../../hooks/useLiveQuery'
import { useI18n } from '../../i18n/context'
import { buildWorkbook } from '../../lib/xlsx'
import { proErrorMessage } from '../../pro/errors'
import { useMembership } from '../../pro/membership'
import { PeriodPicker, usePeriod, type Period } from '../../pro/period'
import { useRoleLabel } from '../../pro/PharmacySwitcher'
import { ProPage } from '../../pro/ProPage'
import { BarChart } from '../../pro/stats/BarChart'
import { downloadBlob } from '../../pro/import/template'

type Metric = 'revenue' | 'profit'

/** Same period on the page of the pharmacy (the URL keeps it). */
const periodQuery = (p: Period) => (p.kind === 'today' ? '' : p.kind === 'custom' ? `?p=custom&from=${p.from}&to=${p.to}` : `?p=${p.kind}`)
/** The statistics page knows today / 7 / 30 / custom: a year is a custom period. */
const statsQuery = (p: Period) => (p.kind === '365' ? `?p=custom&from=${p.from}&to=${p.to}` : periodQuery(p))

const sum = (rows: GroupRow[], key: 'sales' | 'revenue' | 'profit' | 'reservations' | 'present_now' | 'low_stock' | 'expiring_soon') =>
  rows.reduce((total, r) => total + (r[key] ?? 0), 0)

function Figure({ label, children }: { label: string; children: React.ReactNode }) {
  return (
    <div className="flex min-w-0 flex-col gap-0.5">
      <dt className="text-xs text-slate">{label}</dt>
      <dd className="font-bold break-words">{children}</dd>
    </div>
  )
}

/** Group dashboard (040): every pharmacy of the account for a period, ranked by profit. */
export default function OverviewPage() {
  const { t } = useI18n()
  const tg = t.group
  const { membership, loading } = useMembership()
  const [period, setPeriod] = usePeriod('today')
  const [metric, setMetric] = useState<Metric>('revenue')
  const q = useLiveQuery(`group-${period.from}-${period.to}`, () => getGroupSummary(period.from, period.to), undefined, 60_000)
  const owner = isManagerRole(membership?.role)
  const viewer = useAccountKind().kind === 'viewer'
  const invites = useMyViewerLinks().links.filter((l) => l.direction === 'incoming').length

  return (
    <ProPage title={viewer ? t.viewer.summaryTitle : tg.title} subtitle={tg.lead} icon={Building2} back={viewer ? null : '/pro'}>
      {viewer && invites > 0 && (
        <Alert kind="info">
          {t.viewer.invitesBanner.replace('{n}', String(invites))}{' '}
          <Link to="/pro/links" className="font-semibold underline">
            {t.viewer.openLinks}
          </Link>
        </Alert>
      )}
      {viewer && q.state === 'ok' && q.data.length === 0 && (
        <section className="flex flex-col items-start gap-3 rounded-card bg-white p-5">
          <h2 className="text-base font-bold">{t.viewer.empty.title}</h2>
          <p className="text-sm text-slate">{t.viewer.empty.text}</p>
          <Link to="/pro/links" className="inline-flex h-11 items-center rounded-control bg-navy px-4 font-semibold text-white">
            {t.viewer.empty.cta}
          </Link>
        </section>
      )}
      <PeriodPicker period={period} onChange={setPeriod} />
      {loading || q.state === 'loading' ? (
        <p role="status" className="inline-flex items-center gap-2 text-slate">
          <LoaderCircle size={18} aria-hidden="true" className="motion-safe:animate-spin" />
          {t.common.loading}
        </p>
      ) : q.state === 'error' ? (
        <Alert kind="error">
          {tg.loadError}{' '}
          <button type="button" className="font-semibold underline" onClick={() => void q.reload()}>
            {tg.retry}
          </button>
        </Alert>
      ) : (
        <Dashboard rows={q.data} period={period} metric={metric} setMetric={setMetric} viewer={viewer} />
      )}
      {!viewer && (
      <div className="flex flex-wrap gap-2">
        {owner && (
          <Link to="/pro/create?new=1" className="inline-flex h-11 items-center gap-2 rounded-control border border-edge bg-white px-4 font-medium">
            <Plus size={18} aria-hidden="true" />
            {t.multi.addPharmacy}
          </Link>
        )}
        <Link to="/pro/join?another=1" className="inline-flex h-11 items-center gap-2 rounded-control border border-edge bg-white px-4 font-medium">
          {t.pro.joinTitle}
        </Link>
      </div>
      )}
    </ProPage>
  )
}

function Dashboard({ rows, period, metric, setMetric, viewer }: { rows: GroupRow[]; period: Period; metric: Metric; setMetric: (m: Metric) => void; viewer: boolean }) {
  const { t, dir } = useI18n()
  const tg = t.group
  const navigate = useNavigate()
  const { setActive } = useMembership()
  const roleLabel = useRoleLabel()
  const open = rows.filter((r) => r.has_access)
  const lockedCount = rows.length - open.length
  const withMoney = open.filter((r) => r.revenue !== null)
  const partialMoney = withMoney.length < open.length
  const showChart = withMoney.length > 1
  const chartRows = [...withMoney].sort((a, b) => (b[metric] ?? 0) - (a[metric] ?? 0))
  const go = (r: GroupRow, to: string) => {
    setActive(r.pharmacy_id)
    void navigate(to)
  }

  return (
    <>
      {withMoney.length > 0 && (
        <section aria-label={tg.total} className="flex flex-col gap-3 rounded-[22px] bg-navy p-5 text-white">
          <h2 className="text-sm font-bold text-lime">{tg.total}</h2>
          <dl className={`grid grid-cols-2 gap-4 ${viewer ? 'lg:grid-cols-3' : 'lg:grid-cols-4'}`}>
            <div>
              <dt className="text-xs text-on-navy-muted">{tg.revenue}</dt>
              <dd className="font-display text-[22px] font-extrabold">
                <Price value={sum(withMoney, 'revenue')} />
              </dd>
            </div>
            <div>
              <dt className="text-xs text-on-navy-muted">{tg.profit}</dt>
              <dd className="font-display text-[22px] font-extrabold">
                <Price value={sum(withMoney, 'profit')} />
              </dd>
            </div>
            <div>
              <dt className="text-xs text-on-navy-muted">{tg.sales}</dt>
              <dd className="font-display text-[22px] font-extrabold">
                <Num value={sum(open, 'sales')} />
              </dd>
            </div>
            {!viewer && (
              <div>
                <dt className="text-xs text-on-navy-muted">{tg.reservations}</dt>
                <dd className="font-display text-[22px] font-extrabold">
                  <Num value={sum(open, 'reservations')} />
                </dd>
              </div>
            )}
          </dl>
          {withMoney.some((r) => r.returns) && (
            <p className="text-sm font-semibold text-on-navy">
              {t.returns.total}: <Price value={-withMoney.reduce((total, r) => total + (r.returns ?? 0), 0)} />
            </p>
          )}
          {(partialMoney || lockedCount > 0) && (
            <p className="text-xs text-on-navy-muted">
              {partialMoney && tg.totalNote} {lockedCount > 0 && <Template text={tg.lockedCount} values={{ n: <Num value={lockedCount} /> }} />}
            </p>
          )}
        </section>
      )}

      {showChart && (
        <section className="flex flex-col gap-3 rounded-card bg-white p-4">
          <div className="flex flex-wrap items-center justify-between gap-2">
            <h2 className="text-base font-bold">{tg.chart}</h2>
            <ChipRow label={tg.chartBy}>
              {(['revenue', 'profit'] as Metric[]).map((m) => (
                <Chip key={m} selected={metric === m} onClick={() => setMetric(m)}>
                  {tg[m]}
                </Chip>
              ))}
            </ChipRow>
          </div>
          <BarChart
            caption={tg.chartCaption.replace('{what}', tg[metric])}
            tickEvery={1}
            bars={chartRows.map((r) => ({
              key: r.pharmacy_id,
              value: Math.max(r[metric] ?? 0, 0),
              tick: <bdi>{r.name.length > 9 ? `${r.name.slice(0, 8)}…` : r.name}</bdi>,
              label: <bdi>{r.name}</bdi>,
              valueText: <Price value={r[metric] ?? 0} />,
            }))}
          />
        </section>
      )}

      <section aria-label={tg.ranking} className="flex flex-col gap-3">
        <h2 className="flex items-center gap-2 text-base font-bold">
          <Trophy size={18} aria-hidden="true" className="text-teal-dark" />
          {tg.ranking}
        </h2>
        <ul className="grid gap-3 lg:grid-cols-2">
          {rows.map((r, i) => (
            <li key={r.pharmacy_id} className="flex flex-col gap-3 rounded-card bg-white p-4">
              <div className="flex flex-wrap items-center gap-2">
                {r.has_access && r.profit !== null && (
                  <span className="flex size-7 items-center justify-center rounded-full bg-lime text-xs font-extrabold text-navy" title={tg.rank.replace('{n}', String(i + 1))}>
                    <Num value={i + 1} />
                  </span>
                )}
                <h3 className="text-base font-bold">
                  <bdi>{r.name}</bdi>
                </h3>
                <span className="text-xs text-slate">{roleLabel(r.role)}</span>
                <span className="inline-flex items-center gap-1 rounded-full bg-mist px-2.5 py-0.5 text-xs font-semibold">
                  {r.is_open ? <CircleCheck size={13} aria-hidden="true" /> : <CircleX size={13} aria-hidden="true" />}
                  {r.is_open ? tg.open : tg.closed}
                </span>
                <span className="inline-flex items-center gap-1 rounded-full bg-mist px-2.5 py-0.5 text-xs font-semibold">
                  {!r.has_access && <Lock size={13} aria-hidden="true" />}
                  {tg.states[r.state]}
                </span>
              </div>

              {r.has_access ? (
                <dl className="grid grid-cols-2 gap-3 text-sm sm:grid-cols-3">
                  <Figure label={tg.revenue}>{r.revenue === null ? <span className="text-slate">—</span> : <Price value={r.revenue} />}</Figure>
                  <Figure label={tg.profit}>{r.profit === null ? <span className="text-slate">—</span> : <Price value={r.profit} />}</Figure>
                  {!!r.returns && (
                    <Figure label={t.returns.total}>
                      <Price value={-r.returns} />
                    </Figure>
                  )}
                  <Figure label={tg.sales}>
                    <Num value={r.sales ?? 0} />
                  </Figure>
                  {!viewer && (
                    <Figure label={tg.reservations}>
                      <Num value={r.reservations ?? 0} />
                    </Figure>
                  )}
                  <Figure label={tg.lowStock}>
                    <Num value={(r.low_stock ?? 0) + (r.out_stock ?? 0)} />
                  </Figure>
                  <Figure label={tg.expiring}>
                    <Num value={r.expiring_soon ?? 0} />
                  </Figure>
                  <Figure label={tg.present}>
                    <Num value={r.present_now ?? 0} />
                  </Figure>
                  {r.subscription_ends_at && (
                    <Figure label={tg.endsOn}>
                      <DateText day={r.subscription_ends_at.slice(0, 10)} />
                    </Figure>
                  )}
                </dl>
              ) : (
                <p className="flex items-start gap-2 rounded-control bg-mist p-3 text-sm text-slate">
                  <Lock size={16} aria-hidden="true" className="mt-0.5 shrink-0" />
                  {tg.locked}
                </p>
              )}

              <div className="flex flex-wrap gap-2">
                {r.has_access && r.role !== 'worker' && (
                  <button
                    type="button"
                    className="inline-flex h-11 items-center justify-center rounded-control bg-navy px-4 font-medium text-white"
                    onClick={() => go(r, `/pro/stats${statsQuery(period)}`)}
                  >
                    {tg.openStats}
                  </button>
                )}
                {r.has_access && (
                  <button
                    type="button"
                    className="inline-flex h-11 items-center justify-center rounded-control border border-edge bg-white px-4 font-medium"
                    onClick={() => go(r, `/pro/transactions${periodQuery(period)}`)}
                  >
                    {tg.openLog}
                  </button>
                )}
                {!viewer && !r.has_access && isManagerRole(r.role) && (
                  <button type="button" className="inline-flex h-11 items-center justify-center rounded-control bg-navy px-4 font-medium text-white" onClick={() => go(r, '/pro/subscription')}>
                    {tg.renew}
                  </button>
                )}
                <button type="button" className="inline-flex h-11 items-center justify-center rounded-control border border-edge bg-white px-4 font-medium" onClick={() => go(r, viewer ? '/pro/pharmacy' : '/pro')}>
                  {t.multi.openIt}
                </button>
              </div>
            </li>
          ))}
        </ul>
      </section>

      <ExportButton rows={rows} period={period} rtl={dir === 'rtl'} />
    </>
  )
}

function ExportButton({ rows, period, rtl }: { rows: GroupRow[]; period: Period; rtl: boolean }) {
  const { t } = useI18n()
  const roleLabel = useRoleLabel()
  const tg = t.group
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<string | null>(null)
  const run = async () => {
    setBusy(true)
    setError(null)
    try {
      const blob = await buildWorkbook([
        {
          name: tg.sheet,
          headers: [...tg.headers, t.returns.total],
          rightToLeft: rtl,
          rows: rows.map((r) => [
            r.name,
            roleLabel(r.role),
            tg.states[r.state],
            r.subscription_ends_at?.slice(0, 10) ?? null,
            r.sales,
            r.boxes,
            r.revenue,
            r.cost,
            r.profit,
            r.reservations,
            r.reservations_collected,
            r.low_stock,
            r.out_stock,
            r.expiring_soon,
            r.expired,
            r.present_now,
            r.returns ? -r.returns : null,
          ]),
        },
      ])
      downloadBlob(blob, `dawai-groupe-${period.from}_${period.to}.xlsx`)
    } catch (e) {
      setError(proErrorMessage(e, t))
    } finally {
      setBusy(false)
    }
  }
  return (
    <div className="flex flex-col gap-2">
      <Button type="button" variant="secondary" loading={busy} loadingLabel={tg.exporting} className="self-start" onClick={() => void run()}>
        <Download size={18} aria-hidden="true" />
        {tg.exportExcel}
      </Button>
      {error && <Alert kind="error">{error}</Alert>}
    </div>
  )
}
