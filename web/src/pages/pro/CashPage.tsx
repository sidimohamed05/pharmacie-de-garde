import { Download, LoaderCircle, Receipt, Wallet } from 'lucide-react'
import { useEffect, useState, type FormEvent } from 'react'
import { Link, Navigate } from 'react-router'
import { AmountEcho } from '../../components/AmountEcho'
import { Alert, Button, Form, TextField } from '../../components/Form'
import { DateText, Num, Price, TimeOfDay } from '../../components/Numbers'
import { Plural } from '../../components/Template'
import { closeCash, getCashDay, getPaymentSummary, type CashDay, type PaymentSummary } from '../../data'
import { useI18n } from '../../i18n/context'
import { amountDraft, parseAmount } from '../../lib/amount'
import { addDays, nouakchottToday } from '../../lib/days'
import { buildWorkbook } from '../../lib/xlsx'
import { proErrorMessage } from '../../pro/errors'
import { downloadBlob } from '../../pro/import/template'
import { useMembership } from '../../pro/membership'
import { PeriodPicker, usePeriod } from '../../pro/period'
import { ProPage } from '../../pro/ProPage'
import { methodTone, useMethods } from '../../pro/sales/methods'

const card = 'flex flex-col gap-3 rounded-card border border-edge bg-white p-4'

/** /pro/cash — summary of a period per payment method, and the closing of a single day (050). */
export default function CashPage() {
  const { t } = useI18n()
  const { membership, loading } = useMembership()
  if (loading) return null
  if (!membership || membership.status !== 'active') return <Navigate to="/pro" replace />
  return (
    <ProPage title={t.till.title} subtitle={<bdi>{membership.pharmacy.name}</bdi>} icon={Wallet} back="/pro">
      <Till key={membership.pharmacy_id} pharmacyId={membership.pharmacy_id} readOnly={membership.role === 'viewer'} worker={membership.role === 'worker'} />
    </ProPage>
  )
}

function Loading() {
  const { t } = useI18n()
  return (
    <p role="status" className="inline-flex items-center gap-2 text-slate">
      <LoaderCircle size={18} aria-hidden="true" className="motion-safe:animate-spin" />
      {t.common.loading}
    </p>
  )
}

function Till({ pharmacyId, readOnly, worker }: { pharmacyId: string; readOnly: boolean; worker: boolean }) {
  const { t } = useI18n()
  const [period, setPeriod] = usePeriod('today')
  const { name } = useMethods(pharmacyId)
  const oneDay = period.from === period.to
  return (
    <>
      <PeriodPicker period={period} onChange={setPeriod} />
      {worker && <p className="text-sm text-slate">{t.till.own}</p>}
      <Summary pharmacyId={pharmacyId} from={period.from} to={period.to} name={name} />
      <Link
        to={`/pro/transactions?p=${period.kind}${period.kind === 'custom' ? `&from=${period.from}&to=${period.to}` : ''}`}
        className="inline-flex h-11 items-center gap-2 self-start rounded-control border border-edge bg-white px-4 font-semibold hover:bg-mist"
      >
        <Receipt size={18} aria-hidden="true" />
        {t.till.viewList}
      </Link>
      {oneDay && <Closing key={period.from} pharmacyId={pharmacyId} day={period.from} name={name} readOnly={readOnly} />}
    </>
  )
}

function Summary({ pharmacyId, from, to, name }: { pharmacyId: string; from: string; to: string; name: (code: string) => string }) {
  const { t } = useI18n()
  const tc = t.till
  const [data, setData] = useState<PaymentSummary | null>(null)
  const [error, setError] = useState<string | null>(null)

  useEffect(() => {
    let active = true
    setData(null)
    setError(null)
    getPaymentSummary(pharmacyId, from, to, 'day')
      .then((d) => active && setData(d))
      .catch((e) => active && setError(proErrorMessage(e, t)))
    return () => {
      active = false
    }
  }, [pharmacyId, from, to, t])

  if (error) return <Alert kind="error">{error}</Alert>
  if (!data) return <Loading />
  const parts = [
    ...data.methods.map((m) => ({ code: m.method, label: name(m.method), amount: m.amount })),
    { code: '', label: tc.unrecorded, amount: data.unrecorded },
  ].filter((p) => p.amount !== 0)
  // A method can be negative: more was given back through it than it brought in.
  const paid = parts.reduce((sum, p) => sum + Math.max(0, p.amount), 0)
  return (
    <section className={card}>
      <dl className="flex flex-col gap-2">
        <div>
          <dt className="text-sm text-slate">{tc.total}</dt>
          <dd className="text-3xl font-extrabold">
            <Price value={data.total} />
          </dd>
        </div>
        <div className="flex flex-wrap gap-x-5 gap-y-1 text-sm">
          <div className="flex gap-1.5">
            <dt className="text-slate">{tc.operations}</dt>
            <dd className="font-bold">
              <Num value={data.operations} />
            </dd>
          </div>
          <div className="flex gap-1.5">
            <dt className="text-slate">{tc.discounts}</dt>
            <dd className="font-bold">
              <Price value={data.discounts} />
            </dd>
          </div>
          {!!data.returns && (
            <div className="flex gap-1.5">
              <dt className="text-slate">{t.returns.total}</dt>
              <dd className="font-bold text-warn-ink">
                <Price value={-data.returns} />
              </dd>
            </div>
          )}
        </div>
      </dl>
      {data.operations === 0 && !data.returns ? (
        <p className="text-slate">{tc.empty}</p>
      ) : (
        <ul aria-label={tc.byMethod} className="flex flex-wrap gap-2 border-t border-edge pt-3">
          {parts.map((p) => (
            <li key={p.code} className={`flex flex-wrap items-baseline gap-x-2 rounded-control px-3 py-2 ${methodTone(p.code)}`}>
              <span className="text-sm font-semibold">{p.label}</span>
              <span className="text-base font-bold">
                <Price value={p.amount} />
              </span>
              {p.amount > 0 && paid > 0 && (
                <span className="text-xs">
                  <Num value={p.amount / paid} options={{ style: 'percent', maximumFractionDigits: 0 }} />
                </span>
              )}
            </li>
          ))}
        </ul>
      )}
    </section>
  )
}

function Closing({ pharmacyId, day, name, readOnly }: { pharmacyId: string; day: string; name: (code: string) => string; readOnly: boolean }) {
  const { t, dir } = useI18n()
  const tc = t.till
  const [data, setData] = useState<CashDay | null>(null)
  const [counted, setCounted] = useState<Record<string, string>>({})
  const [note, setNote] = useState('')
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<string | null>(null)
  const [done, setDone] = useState(false)
  const [version, setVersion] = useState(0)
  // One closing per attempt: a lost answer sent again is recorded once.
  const [key, setKey] = useState(() => crypto.randomUUID())

  useEffect(() => {
    let active = true
    getCashDay(pharmacyId, day)
      .then((d) => {
        if (!active) return
        setData(d)
        setError(null)
      })
      .catch((e) => active && setError(proErrorMessage(e, t)))
    return () => {
      active = false
    }
  }, [pharmacyId, day, version, t])

  const expected = data?.expected ?? []
  // The server records no closing further than 31 days back.
  const locked = readOnly || day < addDays(nouakchottToday(), -31)
  const typed = (method: string) => (counted[method] ?? '').trim()
  // Cash is counted by hand; an electronic field left empty counts what is expected.
  const ready = expected.length > 0 && expected.every((e) => (e.method !== 'cash' && !typed(e.method)) || parseAmount(typed(e.method)) !== null)
  // Credit is what the sales say: there is nothing to count.
  const countable = (method: string) => !locked && method !== 'credit'

  const submit = async (event: FormEvent) => {
    event.preventDefault()
    if (!ready) return
    setBusy(true)
    setError(null)
    setDone(false)
    try {
      const entered = expected.filter((e) => typed(e.method)).map((e) => ({ method: e.method, counted: parseAmount(typed(e.method))! }))
      await closeCash(pharmacyId, day, entered, note.trim(), key)
      setDone(true)
      setCounted({})
      setNote('')
      setKey(crypto.randomUUID())
      setVersion((v) => v + 1)
    } catch (e) {
      setError(proErrorMessage(e, t))
    } finally {
      setBusy(false)
    }
  }

  const exportExcel = async () => {
    if (!data) return
    const blob = await buildWorkbook([
      {
        name: tc.sheetCloses,
        rightToLeft: dir === 'rtl',
        headers: [tc.date, tc.by, tc.method, tc.expected, tc.counted, tc.difference, tc.note],
        rows: data.closes.flatMap((c) =>
          c.lines.map((l) => [new Date(c.closed_at).toISOString().slice(0, 16).replace('T', ' '), c.by, name(l.method), l.expected, l.counted, l.difference, c.note]),
        ),
      },
    ])
    downloadBlob(blob, `dawai-closing-${day}.xlsx`)
  }

  return (
    <section className={`${card} mb-4`}>
      <h2 className="text-lg font-bold">
        {tc.closing} · <DateText day={day} />
      </h2>
      {!data ? (
        !error && <Loading />
      ) : (
        <>
          {(!!data.supplier_cash_out || !!data.supplier_cash_in || !!data.customer_cash_in || !!data.returns_total || !!data.supplier_cash_void) && (
            <dl className="flex flex-col gap-1 rounded-control bg-mist p-3 text-sm font-semibold">
              {!!data.returns_total && (
                <div className="flex justify-between gap-2 text-warn-ink">
                  <dt>
                    {t.returns.total}
                    {data.returns_cash !== data.returns_total && !!data.returns_cash && (
                      <>
                        {' '}
                        ({name('cash')}: <Price value={-data.returns_cash} />)
                      </>
                    )}
                  </dt>
                  <dd>
                    <Price value={-data.returns_total} />
                  </dd>
                </div>
              )}
              {!!data.supplier_cash_void && (
                <div className="flex justify-between gap-2">
                  <dt>{t.purchases.voidedPayment}</dt>
                  <dd>
                    <Price value={data.supplier_cash_void} />
                  </dd>
                </div>
              )}
              {!!data.customer_cash_in && (
                <div className="flex justify-between gap-2">
                  <dt>{t.parties.journal.kinds.collection}</dt>
                  <dd>
                    <Price value={data.customer_cash_in} />
                  </dd>
                </div>
              )}
              {!!data.supplier_cash_out && (
                <div className="flex justify-between gap-2">
                  <dt>{t.purchases.cashOut}</dt>
                  <dd>
                    <Price value={data.supplier_cash_out} />
                  </dd>
                </div>
              )}
              {!!data.supplier_cash_in && (
                <div className="flex justify-between gap-2">
                  <dt>{t.purchases.cashIn}</dt>
                  <dd>
                    <Price value={data.supplier_cash_in} />
                  </dd>
                </div>
              )}
            </dl>
          )}
          {expected.length === 0 ? (
            <p className="text-slate">{tc.nothingExpected}</p>
          ) : (
            <Form onSubmit={submit} className="flex flex-col gap-3">
              {expected.map((e) => {
                const value = parseAmount(counted[e.method] ?? '')
                const difference = value === null ? null : Math.round((value - e.amount) * 100) / 100
                return (
                  <div key={e.method} className="flex flex-col gap-2 rounded-control border border-edge p-3">
                    <p className="flex justify-between gap-2 font-bold">
                      <span>{name(e.method)}</span>
                      <span>
                        {tc.expected}: <Price value={e.amount} />
                      </span>
                    </p>
                    {countable(e.method) && (
                      <TextField
                        label={tc.counted}
                        inputMode="decimal"
                        dir="ltr"
                        autoComplete="off"
                        value={counted[e.method] ?? ''}
                        placeholder={e.method === 'cash' ? undefined : String(e.amount)}
                        onChange={(ev) => setCounted((c) => ({ ...c, [e.method]: amountDraft(ev.target.value) }))}
                        hint={
                          <>
                            <AmountEcho text={counted[e.method] ?? ''} />
                            {e.method !== 'cash' && !typed(e.method) && <span className="text-slate">{tc.automatic}</span>}
                          </>
                        }
                      />
                    )}
                    {difference !== null && (
                      <p className={`font-semibold ${difference === 0 ? 'text-teal-dark' : 'text-danger'}`}>
                        {tc.difference}: <Price value={difference} />
                      </p>
                    )}
                  </div>
                )
              })}
              {!locked && (
                <>
                  <TextField label={tc.note} maxLength={300} value={note} onChange={(e) => setNote(e.target.value)} />
                  <Button type="submit" loading={busy} disabled={!ready} className="self-start">
                    {tc.close}
                  </Button>
                </>
              )}
            </Form>
          )}
          {done && <Alert kind="success">{tc.closed}</Alert>}
          {data.closes.length > 0 && (
            <>
              <h3 className="font-bold">{tc.history}</h3>
              <ul className="flex flex-col gap-2">
                {data.closes.map((c) => (
                  <li key={c.id} className="rounded-control border border-edge p-3 text-sm">
                    <p className="font-semibold">
                      <TimeOfDay iso={c.closed_at} /> · {tc.by} <bdi>{c.by ?? t.transactions.deletedAccount}</bdi>
                    </p>
                    {c.lines.map((l) => (
                      <p key={l.method} className="flex flex-wrap gap-x-3">
                        <span className="font-semibold">{name(l.method)}</span>
                        <span>
                          {tc.expected}: <Price value={l.expected} />
                        </span>
                        <span>
                          {tc.counted}: <Price value={l.counted} />
                        </span>
                        <span className={l.difference === 0 ? 'text-teal-dark' : 'font-semibold text-danger'}>
                          {tc.difference}: <Price value={l.difference} />
                        </span>
                      </p>
                    ))}
                    {c.note && <p className="text-slate">{c.note}</p>}
                    {c.changed_ids && c.changed_ids.length > 0 && (
                      <Link
                        to={`/pro/transactions?p=custom&from=${day}&to=${day}&ids=${c.changed_ids.join(',')}`}
                        className="mt-1 inline-flex min-h-11 items-center font-semibold text-warn-ink underline"
                      >
                        <Plural n={c.changed_ids.length} forms={tc.changedAfter} />
                      </Link>
                    )}
                    {c.returned_ids && c.returned_ids.length > 0 && (
                      <Link
                        to={`/pro/transactions?p=custom&from=${day}&to=${day}&ids=${c.returned_ids.join(',')}`}
                        className="mt-1 flex min-h-11 items-center font-semibold text-warn-ink underline"
                      >
                        <Plural n={c.returned_ids.length} forms={t.returns.closingAfter} />
                      </Link>
                    )}
                  </li>
                ))}
              </ul>
              <Button type="button" variant="secondary" className="self-start" onClick={() => void exportExcel()}>
                <Download size={18} aria-hidden="true" />
                {tc.export}
              </Button>
            </>
          )}
        </>
      )}
      {error && <Alert kind="error">{error}</Alert>}
    </section>
  )
}
