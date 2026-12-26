import { Download, LoaderCircle, Wallet } from 'lucide-react'
import { useCallback, useEffect, useState, type FormEvent } from 'react'
import { Link, Navigate, useSearchParams } from 'react-router'
import { AmountEcho } from '../../components/AmountEcho'
import { Alert, Button, Form, TextField } from '../../components/Form'
import { DateText, MonthText, Num, Price, TimeOfDay } from '../../components/Numbers'
import { Plural } from '../../components/Template'
import { closeCash, getCashDay, getPaymentSummary, getSaleSettings, type CashDay, type PaymentSummary, type SalePaymentMethod } from '../../data'
import { useI18n } from '../../i18n/context'
import { amountDraft, parseAmount } from '../../lib/amount'
import { addDays, isDay, nouakchottToday } from '../../lib/days'
import { buildWorkbook } from '../../lib/xlsx'
import { methodName } from '../../pro/cart/methodName'
import { proErrorMessage } from '../../pro/errors'
import { downloadBlob } from '../../pro/import/template'
import { useMembership } from '../../pro/membership'
import { PeriodPicker, usePeriod } from '../../pro/period'
import { ProPage } from '../../pro/ProPage'

const card = 'flex flex-col gap-3 rounded-card bg-white p-4'

/** /pro/cash — money per payment method (by day or month) and the daily closing of the till (050). */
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
  const { t, lang } = useI18n()
  const tc = t.till
  const [methods, setMethods] = useState<SalePaymentMethod[]>([])
  useEffect(() => {
    let active = true
    getSaleSettings(pharmacyId)
      .then((s) => active && setMethods(s.methods))
      .catch(() => undefined)
    return () => {
      active = false
    }
  }, [pharmacyId])
  const name = useCallback(
    (code: string) => {
      const m = methods.find((x) => x.code === code)
      return m ? methodName(m, lang) : code
    },
    [methods, lang],
  )
  return (
    <>
      {worker && <p className="rounded-card bg-white p-4 text-sm text-slate">{tc.own}</p>}
      <Summary pharmacyId={pharmacyId} name={name} />
      <Closing pharmacyId={pharmacyId} name={name} readOnly={readOnly} />
    </>
  )
}

function Summary({ pharmacyId, name }: { pharmacyId: string; name: (code: string) => string }) {
  const { t, dir } = useI18n()
  const tc = t.till
  const [period, setPeriod] = usePeriod('7')
  const [by, setBy] = useState<'day' | 'month'>('day')
  const [data, setData] = useState<PaymentSummary | null>(null)
  const [error, setError] = useState<string | null>(null)

  useEffect(() => {
    let active = true
    setData(null)
    setError(null)
    getPaymentSummary(pharmacyId, period.from, period.to, by)
      .then((d) => active && setData(d))
      .catch((e) => active && setError(proErrorMessage(e, t)))
    return () => {
      active = false
    }
  }, [pharmacyId, period.from, period.to, by, t])

  const codes = data?.methods.map((m) => m.method) ?? []
  const tab = (active: boolean) => `h-11 flex-1 rounded-control border px-3 text-sm font-semibold ${active ? 'border-teal bg-teal-soft text-navy' : 'border-edge bg-white text-slate'}`
  const label = (day: string) => (by === 'day' ? <DateText day={day} /> : <MonthText day={day} />)

  const exportExcel = async () => {
    if (!data) return
    const blob = await buildWorkbook([
      {
        name: tc.sheetPeriods,
        rightToLeft: dir === 'rtl',
        headers: [tc.date, tc.operations, tc.total, tc.discounts, ...codes.map(name)],
        rows: data.periods.map((p) => [by === 'day' ? p.period : p.period.slice(0, 7), p.operations, p.total, p.discounts, ...codes.map((c) => p.methods[c] ?? 0)]),
      },
    ])
    downloadBlob(blob, `dawai-till-${period.from}_${period.to}.xlsx`)
  }

  return (
    <>
      <PeriodPicker period={period} onChange={setPeriod} />
      <div role="group" aria-label={tc.period} className="flex gap-2">
        <button type="button" aria-pressed={by === 'day'} className={tab(by === 'day')} onClick={() => setBy('day')}>
          {tc.daily}
        </button>
        <button type="button" aria-pressed={by === 'month'} className={tab(by === 'month')} onClick={() => setBy('month')}>
          {tc.monthly}
        </button>
      </div>
      {error && <Alert kind="error">{error}</Alert>}
      {!data ? (
        !error && <Loading />
      ) : (
        <section className={card}>
          <dl className="grid grid-cols-3 gap-2">
            <div>
              <dt className="text-xs text-slate">{tc.total}</dt>
              <dd className="text-xl font-extrabold">
                <Price value={data.total} />
              </dd>
            </div>
            <div>
              <dt className="text-xs text-slate">{tc.operations}</dt>
              <dd className="text-xl font-extrabold">
                <Num value={data.operations} />
              </dd>
            </div>
            <div>
              <dt className="text-xs text-slate">{tc.discounts}</dt>
              <dd className="text-xl font-extrabold">
                <Price value={data.discounts} />
              </dd>
            </div>
          </dl>
          <h2 className="font-bold">{tc.byMethod}</h2>
          <ul className="flex flex-col divide-y divide-edge">
            {data.methods.map((m) => (
              <li key={m.method} className="flex justify-between gap-3 py-2">
                <span>{name(m.method)}</span>
                <span className="font-bold">
                  <Price value={m.amount} />
                </span>
              </li>
            ))}
            {data.unrecorded > 0 && (
              <li className="flex justify-between gap-3 py-2 text-slate">
                <span>{tc.unrecorded}</span>
                <Price value={data.unrecorded} />
              </li>
            )}
          </ul>
          {data.periods.length === 0 ? (
            <p className="text-slate">{tc.empty}</p>
          ) : (
            <ul className="flex flex-col gap-2">
              {data.periods.map((p) => (
                <li key={p.period} className="rounded-control border border-edge p-3">
                  <p className="flex flex-wrap justify-between gap-2 font-bold">
                    {label(p.period)}
                    <Price value={p.total} />
                  </p>
                  <p className="flex flex-wrap gap-x-3 text-sm text-slate">
                    <span>
                      {tc.operations}: <Num value={p.operations} />
                    </span>
                    {p.discounts > 0 && (
                      <span>
                        {tc.discounts}: <Price value={p.discounts} />
                      </span>
                    )}
                    {Object.entries(p.methods).map(([code, amount]) => (
                      <span key={code}>
                        {name(code)}: <Price value={amount} />
                      </span>
                    ))}
                  </p>
                </li>
              ))}
            </ul>
          )}
          <Button type="button" variant="secondary" className="self-start" disabled={data.periods.length === 0} onClick={() => void exportExcel()}>
            <Download size={18} aria-hidden="true" />
            {tc.export}
          </Button>
        </section>
      )}
    </>
  )
}

function Closing({ pharmacyId, name, readOnly }: { pharmacyId: string; name: (code: string) => string; readOnly: boolean }) {
  const { t, dir } = useI18n()
  const tc = t.till
  // The day is kept in the URL: coming back from the corrected sales shows the same closing.
  const [params, setParams] = useSearchParams()
  const asked = params.get('day')
  const day = isDay(asked) && asked <= nouakchottToday() ? asked : nouakchottToday()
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
  const typed = (method: string) => (counted[method] ?? '').trim()
  // Cash is counted by hand; an electronic field left empty counts what is expected.
  const ready = expected.length > 0 && expected.every((e) => (e.method !== 'cash' && !typed(e.method)) || parseAmount(typed(e.method)) !== null)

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

  const today = nouakchottToday()
  return (
    <section className={`${card} mb-4`}>
      <h2 className="text-lg font-bold">{tc.closing}</h2>
      <label className="flex max-w-60 flex-col gap-1.5 text-sm font-medium">
        {tc.day}
        <input
          type="date"
          dir="ltr"
          className="h-11 rounded-control border border-edge bg-white px-3"
          value={day}
          min={addDays(today, -31)}
          max={today}
          onChange={(e) => {
            if (!e.target.value) return
            const next = e.target.value
            setParams(
              (old) => {
                const out = new URLSearchParams(old)
                out.set('day', next)
                return out
              },
              { replace: true },
            )
            setData(null)
            setCounted({})
            setDone(false)
            setKey(crypto.randomUUID())
          }}
        />
      </label>
      {!data ? (
        !error && <Loading />
      ) : (
        <>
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
                    {!readOnly && (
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
              {!readOnly && (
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
