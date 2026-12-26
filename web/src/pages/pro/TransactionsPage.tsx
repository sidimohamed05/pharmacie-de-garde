import { Download, LoaderCircle, Receipt, Search } from 'lucide-react'
import { useEffect, useState } from 'react'
import { Navigate } from 'react-router'
import { Alert, Button } from '../../components/Form'
import { Num, Price, TimeOfDay } from '../../components/Numbers'
import { Template } from '../../components/Template'
import {
  getAllTransactions,
  getSaleExpiries,
  getSellers,
  getTransactions,
  TRANSACTIONS_PAGE,
  type Seller,
  type Transaction,
  type TransactionFilter,
} from '../../data'
import { useI18n } from '../../i18n/context'
import { buildWorkbook } from '../../lib/xlsx'
import { proErrorMessage } from '../../pro/errors'
import { ExpiryDate } from '../../pro/ExpiryDate'
import { downloadBlob } from '../../pro/import/template'
import { useMembership } from '../../pro/membership'
import { PeriodPicker, usePeriod } from '../../pro/period'
import { ProPage } from '../../pro/ProPage'
import { DateText } from '../../components/Numbers'

const field =
  'h-11 w-full rounded-control border border-edge bg-white px-3 text-navy focus-visible:border-navy focus-visible:outline-2 focus-visible:outline-offset-0 focus-visible:outline-navy'

/** /pro/transactions — read-only log of sales and collected reservations (040). A worker sees only his own sales (041), never purchase price or profit. */
export default function TransactionsPage() {
  const { t } = useI18n()
  const { membership, loading } = useMembership()
  if (loading) return null
  if (!membership || membership.status !== 'active') return <Navigate to="/pro" replace />
  return (
    <ProPage title={t.transactions.title} subtitle={<bdi>{membership.pharmacy.name}</bdi>} icon={Receipt} back="/pro" trail={[{ label: t.proNav.home, to: '/pro' }]}>
      <Log pharmacyId={membership.pharmacy_id} canSeeProfit={membership.role !== 'worker'} />
    </ProPage>
  )
}

function Log({ pharmacyId, canSeeProfit }: { pharmacyId: string; canSeeProfit: boolean }) {
  const { t, dir } = useI18n()
  const tt = t.transactions
  const [period, setPeriod] = usePeriod('7')
  const [seller, setSeller] = useState('')
  const [text, setText] = useState('')
  const [query, setQuery] = useState('')
  const [sellers, setSellers] = useState<Seller[]>([])
  const [rows, setRows] = useState<Transaction[] | null>(null)
  const [error, setError] = useState<string | null>(null)
  const [more, setMore] = useState(false)
  const [expiries, setExpiries] = useState<Map<string, string>>(new Map())

  // The date of the box sold, when it had one. Only a detail: a failure leaves the log as it is.
  useEffect(() => {
    let active = true
    if (!rows?.length) return
    getSaleExpiries(pharmacyId, rows.map((r) => r.sale_id))
      .then((d) => active && setExpiries(d))
      .catch(() => undefined)
    return () => {
      active = false
    }
  }, [pharmacyId, rows])

  // The search waits for a pause in typing.
  useEffect(() => {
    const id = setTimeout(() => setQuery(text), 350)
    return () => clearTimeout(id)
  }, [text])

  const filter: TransactionFilter = { from: period.from, to: period.to, seller: seller || null, query }

  useEffect(() => {
    let active = true
    if (!canSeeProfit) return // a worker only sees his own sales (041): no seller filter
    getSellers(pharmacyId, period.from, period.to)
      .then((d) => active && setSellers(d))
      .catch(() => active && setSellers([]))
    return () => {
      active = false
    }
  }, [pharmacyId, period.from, period.to, canSeeProfit])

  useEffect(() => {
    let active = true
    setRows(null)
    setError(null)
    getTransactions(pharmacyId, { from: period.from, to: period.to, seller: seller || null, query })
      .then((d) => active && setRows(d))
      .catch((e) => active && setError(proErrorMessage(e, t)))
    return () => {
      active = false
    }
  }, [pharmacyId, period.from, period.to, seller, query, t])

  const loadMore = async () => {
    if (!rows) return
    setMore(true)
    try {
      const next = await getTransactions(pharmacyId, filter, rows.length)
      setRows([...rows, ...next])
    } catch (e) {
      setError(proErrorMessage(e, t))
    } finally {
      setMore(false)
    }
  }

  const total = rows?.[0]?.total_count ?? 0

  return (
    <>
      <PeriodPicker period={period} onChange={setPeriod} />
      {!canSeeProfit && <p className="rounded-card bg-white p-4 text-sm text-slate">{tt.ownOnly}</p>}
      <div className={`grid gap-3 rounded-card bg-white p-4 ${canSeeProfit ? 'sm:grid-cols-2' : ''}`}>
        {canSeeProfit && (
          <label className="flex flex-col gap-1.5 text-sm font-medium">
            {tt.seller}
            <select className={field} value={seller} onChange={(e) => setSeller(e.target.value)}>
              <option value="">{tt.all}</option>
              {/* Sales of a deleted account have no seller any more: they cannot be filtered on. */}
              {sellers.filter((s) => s.user_id).map((s) => (
                <option key={s.user_id} value={s.user_id}>
                  {s.name ?? s.user_id.slice(0, 6)}
                </option>
              ))}
            </select>
          </label>
        )}
        <label className="flex flex-col gap-1.5 text-sm font-medium">
          {tt.search}
          <span className="relative">
            <Search size={16} aria-hidden="true" className="pointer-events-none absolute inset-y-0 start-3 my-auto text-slate" />
            <input type="search" className={`${field} ps-9`} placeholder={tt.ph} value={text} onChange={(e) => setText(e.target.value)} />
          </span>
        </label>
      </div>

      {error && <Alert kind="error">{error}</Alert>}
      {!rows ? (
        !error && (
          <p role="status" className="inline-flex items-center gap-2 text-slate">
            <LoaderCircle size={18} aria-hidden="true" className="motion-safe:animate-spin" />
            {t.common.loading}
          </p>
        )
      ) : rows.length === 0 ? (
        <p className="rounded-card bg-white p-4 text-slate">{tt.empty}</p>
      ) : (
        <>
          <p className="text-sm text-slate">
            <Template text={tt.count} values={{ n: <Num value={total} /> }} />
          </p>
          <ul className="flex flex-col gap-2">
            {rows.map((r) => (
              <li key={r.sale_id} className="flex flex-col gap-2 rounded-card bg-white p-4">
                <div className="flex flex-wrap items-center justify-between gap-2">
                  <p className="font-bold">
                    <bdi>{r.name}</bdi>
                    {r.form && <span className="font-normal text-slate"> · <bdi>{r.form}</bdi></span>}
                  </p>
                  <span className="rounded-full bg-mist px-2.5 py-0.5 text-xs font-semibold">{r.source === 'sale' ? tt.sale : tt.res}</span>
                </div>
                <p className="text-xs text-slate">
                  <DateText day={new Date(r.sold_at).toISOString().slice(0, 10)} /> · <TimeOfDay iso={r.sold_at} />
                  {' · '}
                  <bdi>{r.seller ?? tt.deletedAccount}</bdi>
                </p>
                <dl className="grid grid-cols-2 gap-2 text-sm sm:grid-cols-3 lg:grid-cols-6">
                  <Cell label={tt.qty}>
                    <Num value={r.quantity} />
                  </Cell>
                  <Cell label={tt.unit}>{r.unit_price === null ? <span className="text-slate">{tt.noprice}</span> : <Price value={r.unit_price} />}</Cell>
                  <Cell label={tt.amount}>{r.amount === null ? '—' : <Price value={r.amount} />}</Cell>
                  {expiries.has(r.sale_id) && (
                    <Cell label={tt.expiry}>
                      <ExpiryDate day={expiries.get(r.sale_id)!} />
                    </Cell>
                  )}
                  {canSeeProfit && (
                    <>
                      <Cell label={tt.buy}>{r.unit_cost === null ? '—' : <Price value={r.unit_cost} />}</Cell>
                      <Cell label={tt.cost}>{r.cost === null ? '—' : <Price value={r.cost} />}</Cell>
                      <Cell label={tt.profit}>{r.profit === null ? '—' : <Price value={r.profit} />}</Cell>
                    </>
                  )}
                </dl>
              </li>
            ))}
          </ul>
          {rows.length < total && (
            <Button type="button" variant="secondary" loading={more} loadingLabel={t.common.loading} className="self-center" onClick={() => void loadMore()}>
              {tt.more} (<Num value={Math.min(TRANSACTIONS_PAGE, total - rows.length)} />)
            </Button>
          )}
        </>
      )}
      <ExportButton pharmacyId={pharmacyId} filter={filter} canSeeProfit={canSeeProfit} rtl={dir === 'rtl'} />
    </>
  )
}

function Cell({ label, children }: { label: string; children: React.ReactNode }) {
  return (
    <div className="flex min-w-0 flex-col gap-0.5">
      <dt className="text-xs text-slate">{label}</dt>
      <dd className="font-semibold break-words">{children}</dd>
    </div>
  )
}

function ExportButton({ pharmacyId, filter, canSeeProfit, rtl }: { pharmacyId: string; filter: TransactionFilter; canSeeProfit: boolean; rtl: boolean }) {
  const { t } = useI18n()
  const tt = t.transactions
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<string | null>(null)
  const run = async () => {
    setBusy(true)
    setError(null)
    try {
      const all = await getAllTransactions(pharmacyId, filter)
      const dates = await getSaleExpiries(pharmacyId, all.map((r) => r.sale_id))
      const blob = await buildWorkbook([
        {
          name: tt.sheet,
          headers: [...tt.headers, ...(canSeeProfit ? tt.headersMoney : []), tt.expiry],
          rightToLeft: rtl,
          rows: all.map((r) => {
            const at = new Date(r.sold_at).toISOString() // Nouakchott = UTC
            const base = [at.slice(0, 10), at.slice(11, 16), r.name, r.form, r.quantity, r.unit_price, r.amount, r.source === 'sale' ? tt.sale : tt.res, r.seller ?? tt.deletedAccount]
            return [...base, ...(canSeeProfit ? [r.unit_cost, r.cost, r.profit] : []), dates.get(r.sale_id) ?? null]
          }),
        },
      ])
      downloadBlob(blob, `dawai-transactions-${filter.from}_${filter.to}.xlsx`)
    } catch (e) {
      setError(proErrorMessage(e, t))
    } finally {
      setBusy(false)
    }
  }
  return (
    <div className="flex flex-col gap-2 pb-4">
      <Button type="button" variant="secondary" loading={busy} loadingLabel={t.group.exporting} className="self-start" onClick={() => void run()}>
        <Download size={18} aria-hidden="true" />
        {t.group.exportExcel}
      </Button>
      {error && <Alert kind="error">{error}</Alert>}
    </div>
  )
}
