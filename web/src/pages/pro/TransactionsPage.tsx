import { ArrowRightLeft, Ban, History, LoaderCircle, Receipt, Search, TriangleAlert, Tag, Undo2, PackagePlus, Wallet, MapPinOff } from 'lucide-react'
import { useEffect, useState, type ReactNode } from 'react'
import { Link, Navigate, useSearchParams } from 'react-router'
import { Alert, Button } from '../../components/Form'
import { DateText, Num, Price, TimeOfDay, Distance } from '../../components/Numbers'
import { Plural, Template } from '../../components/Template'
import { BottomSheet } from '../../components/ui/BottomSheet'
import {
  changeSalePayments,
  getAllSaleTickets,
  isManagerRole,
  getSalesLogTotals,
  getSaleLocationFlags,
  getSaleTickets,
  getSellers,
  TICKETS_PAGE,
  type CartPayment,
  type SalePaymentMethod,
  type SalesLogTotals,
  type Seller,
  type SaleLocationFlag,
  type Ticket,
  type TicketFilter,
} from '../../data'
import { useOnline } from '../../hooks/useOnline'
import { useI18n } from '../../i18n/context'
import { PaymentStep } from '../../pro/cart/PaymentStep'
import { proErrorMessage } from '../../pro/errors'
import { ExpiryDate } from '../../pro/ExpiryDate'
import { useMembership } from '../../pro/membership'
import { PeriodPicker, usePeriod } from '../../pro/period'
import { FinanceTabs } from '../../pro/FinanceTabs'
import { ProPage } from '../../pro/ProPage'
import { useNow } from '../../hooks/useNow'
import { addDays, nouakchottToday } from '../../lib/days'
import { ExportButton } from '../../pro/sales/ExportButton'
import { InvoiceSheet } from '../../pro/invoice/InvoiceSheet'
import { methodTone, useMethods } from '../../pro/sales/methods'
import { canOfferPriceChange, PriceChangeForm, PriceHistory } from '../../pro/sales/priceChange'
import { AddItemForm, AdditionHistory } from '../../pro/sales/addItem'
import { netTotal, ReturnBadge, ReturnBlock, ReturnForm } from '../../pro/sales/returns'

const field =
  'h-11 w-full rounded-control border border-edge bg-white px-3 text-navy focus-visible:border-navy focus-visible:outline-2 focus-visible:outline-offset-0 focus-visible:outline-navy'

/** /pro/transactions — the sales log, read only: one card per sale with its medicines, payments and discounts (050), separated by day. A worker sees only his own (041). */
export default function TransactionsPage() {
  const { t } = useI18n()
  const { membership, loading } = useMembership()
  if (loading) return null
  if (!membership || membership.status !== 'active') return <Navigate to="/pro" replace />
  return (
    <ProPage title={t.transactions.title} subtitle={<bdi>{membership.pharmacy.name}</bdi>} icon={Receipt} back="/pro" trail={[{ label: t.proNav.home, to: '/pro' }]}>
      <FinanceTabs />
      <Log
        key={membership.pharmacy_id}
        pharmacyId={membership.pharmacy_id}
        canSeeProfit={membership.role !== 'worker'}
        canIssue={membership.role !== 'viewer'}
        canEditHeader={isManagerRole(membership.role)}
      />
    </ProPage>
  )
}

/** A sale may be returned or cancelled for this many days, its own included. Corrections: the same day only. */
const RETURN_DAYS = 3

/**
 * /pro/sell/recent — the sales of the last days, where they are corrected. Today's: price, added item, payment,
 * return, cancellation. Older ones: return and cancellation only. Who may do what is the server's answer on each
 * card (a worker: his own); the day limits are this screen's.
 */
export function RecentSalesPage() {
  const { t } = useI18n()
  const { membership, loading } = useMembership()
  // The day changes under a page left open: the limits move with it.
  useNow(60_000)
  const today = nouakchottToday()
  if (loading) return null
  if (!membership || membership.status !== 'active' || membership.role === 'viewer') return <Navigate to="/pro" replace />
  return (
    <ProPage title={t.transactions.recent} subtitle={<bdi>{membership.pharmacy.name}</bdi>} icon={Receipt} back="/pro/sell" width="narrow">
      <Log
        key={`${membership.pharmacy_id}-${today}`}
        pharmacyId={membership.pharmacy_id}
        canSeeProfit={membership.role !== 'worker'}
        recent={{ from: addDays(today, 1 - RETURN_DAYS), today }}
        canIssue
        canEditHeader={isManagerRole(membership.role)}
      />
    </ProPage>
  )
}

/** With `recent` the cards can be corrected; without it the log is read only: invoices and the export. */
function Log({
  pharmacyId,
  canSeeProfit,
  recent,
  canIssue,
  canEditHeader,
}: {
  pharmacyId: string
  canSeeProfit: boolean
  recent?: { from: string; today: string }
  canIssue: boolean
  canEditHeader: boolean
}) {
  const { t } = useI18n()
  const tt = t.transactions
  const [chosen, setPeriod] = usePeriod('7')
  const isRecent = !!recent
  const period = recent ? { kind: 'custom' as const, from: recent.from, to: recent.today } : chosen
  const [seller, setSeller] = useState('')
  const [text, setText] = useState('')
  const [query, setQuery] = useState('')
  const [sellers, setSellers] = useState<Seller[]>([])
  const [rows, setRows] = useState<Ticket[] | null>(null)
  const [total, setTotal] = useState(0)
  const [error, setError] = useState<string | null>(null)
  const [more, setMore] = useState(false)
  const { methods, name } = useMethods(pharmacyId)
  const [editing, setEditing] = useState<Ticket | null>(null)
  // Coming from a closing: only the sales corrected after it (?ids=…, with the day as the period).
  const params = useSearchParams()[0]
  const ids = recent ? null : params.get('ids')
  const [version, setVersion] = useState(0)
  const [giving, setGiving] = useState<{ ticket: Ticket; mode: 'cancel' | 'return' } | null>(null)
  // 071: the sale whose invoice is open.
  const [invoicing, setInvoicing] = useState<string | null>(null)
  const [repricing, setRepricing] = useState<Ticket | null>(null)
  const [adding, setAdding] = useState<Ticket | null>(null)

  // Summary and day totals: the server's figures for these filters, whatever is loaded below.
  const [sums, setSums] = useState<SalesLogTotals | null>(null)
  // A corrected payment moves money between methods: the totals are read again.
  const [corrected, setCorrected] = useState(0)
  // 059: the sales made outside the pharmacy (or without a position), for the cards shown.
  const [flags, setFlags] = useState<Map<string, SaleLocationFlag>>(new Map())
  useEffect(() => {
    let active = true
    if (!rows?.length) return
    getSaleLocationFlags(pharmacyId, rows.slice(-500).map((r) => r.id))
      .then((found) => active && setFlags((old) => new Map([...old, ...found.map((f) => [f.ticket_id, f] as const)])))
      .catch(() => {}) // a viewer does not sell: no flags
    return () => {
      active = false
    }
  }, [pharmacyId, rows])

  // The search waits for a pause in typing.
  useEffect(() => {
    const id = setTimeout(() => setQuery(text), 350)
    return () => clearTimeout(id)
  }, [text])

  const filter: TicketFilter = { from: period.from, to: period.to, seller: seller || null, query }

  useEffect(() => {
    let active = true
    if (!canSeeProfit || isRecent) return // a worker only sees his own sales (041), and the recent list has no seller filter
    getSellers(pharmacyId, period.from, period.to)
      .then((d) => active && setSellers(d))
      .catch(() => active && setSellers([]))
    return () => {
      active = false
    }
  }, [pharmacyId, period.from, period.to, canSeeProfit, isRecent])

  useEffect(() => {
    let active = true
    setRows(null)
    setError(null)
    const asked = { from: period.from, to: period.to, seller: seller || null, query }
    const load = ids
      ? getAllSaleTickets(pharmacyId, asked).then((all) => {
          const wanted = new Set(ids.split(','))
          const tickets = all.filter((r) => wanted.has(r.id))
          return { total_count: tickets.length, tickets }
        })
      : getSaleTickets(pharmacyId, asked)
    load
      .then((d) => {
        if (!active) return
        setRows(d.tickets)
        setTotal(d.total_count)
      })
      .catch((e) => active && setError(proErrorMessage(e, t)))
    return () => {
      active = false
    }
  }, [pharmacyId, period.from, period.to, seller, query, ids, version, t])

  useEffect(() => {
    let active = true
    setSums(null)
    getSalesLogTotals(pharmacyId, { from: period.from, to: period.to, seller: seller || null, query }, ids ? ids.split(',') : null)
      .then((d) => active && setSums(d))
      .catch((e) => active && setError(proErrorMessage(e, t)))
    return () => {
      active = false
    }
  }, [pharmacyId, period.from, period.to, seller, query, ids, corrected, t])

  const loadMore = async () => {
    if (!rows) return
    setMore(true)
    try {
      const next = await getSaleTickets(pharmacyId, filter, rows.length)
      setRows([...rows, ...next.tickets])
      setTotal(next.total_count)
    } catch (e) {
      setError(proErrorMessage(e, t))
    } finally {
      setMore(false)
    }
  }

  // The corrected sale is read again where it is in the list: the list does not jump back to its start.
  const changed = async (id: string) => {
    setEditing(null)
    setGiving(null)
    setCorrected((v) => v + 1)
    if (ids) return setVersion((v) => v + 1)
    const at = rows?.findIndex((r) => r.id === id) ?? -1
    if (at < 0) return
    try {
      const page = await getSaleTickets(pharmacyId, filter, at, 1)
      const next = page.tickets.find((r) => r.id === id)
      if (next) setRows((list) => list?.map((r) => (r.id === id ? next : r)) ?? list)
    } catch (e) {
      setError(proErrorMessage(e, t))
    }
  }

  // What the log holds for the chosen period, with the seller and medicine filters of the screen.
  const ticketsFor = async (from: string, to: string) => {
    const all = await getAllSaleTickets(pharmacyId, { ...filter, from, to })
    const wanted = ids ? new Set(ids.split(',')) : null
    return wanted ? all.filter((r) => wanted.has(r.id)) : all
  }

  // The recent list: an older sale listed for a return made since is outside the limit.
  const soldDay = (r: Ticket) => new Date(r.sold_at).toISOString().slice(0, 10)
  const shown = recent ? (rows?.filter((r) => soldDay(r) >= recent.from) ?? null) : rows

  const actionsOf = (r: Ticket) => ({
    onInvoice: () => setInvoicing(r.id),
    ...(recent && { onGiveBack: (mode: 'cancel' | 'return') => setGiving({ ticket: r, mode }) }),
    ...(recent && soldDay(r) === recent.today && {
      onChangePayment: () => setEditing(r),
      onChangePrice: () => setRepricing(r),
      onAddItem: () => setAdding(r),
    }),
  })

  const groups: { day: string; tickets: Ticket[] }[] = []
  for (const r of shown ?? []) {
    const day = new Date(r.at ?? r.sold_at).toISOString().slice(0, 10)
    const last = groups[groups.length - 1]
    if (last?.day === day) last.tickets.push(r)
    else groups.push({ day, tickets: [r] })
  }
  return (
    <>
      {!recent && (
        <Link to="/pro/cash" className="inline-flex h-11 items-center gap-2 self-start rounded-control border border-edge bg-white px-4 font-semibold hover:bg-mist">
          <Wallet size={18} aria-hidden="true" />
          {t.till.title}
        </Link>
      )}
      {ids ? (
        <div className="flex flex-wrap items-center justify-between gap-2 rounded-card bg-warn-soft p-4">
          <p className="font-semibold">
            {tt.correctedOnly} <DateText day={period.from} />
          </p>
          <Link to="/pro/transactions" className="inline-flex min-h-11 items-center font-semibold text-teal-dark underline">
            {tt.showAll}
          </Link>
        </div>
      ) : (
        !recent && <PeriodPicker period={period} onChange={setPeriod} />
      )}
      {!recent && <ExportButton key={ids ?? ''} ticketsFor={ticketsFor} fixed={ids ? period : null} canSeeProfit={canSeeProfit} methodName={name} />}
      {!canSeeProfit && <p className="rounded-card bg-white p-4 text-sm text-slate">{tt.ownOnly}</p>}
      <div className={`gap-3 rounded-card bg-white p-4 ${ids ? 'hidden' : 'grid'} ${canSeeProfit && !recent ? 'sm:grid-cols-2' : ''}`}>
        {canSeeProfit && !recent && (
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
      {!recent && sums && (sums.operations > 0 || !!sums.returns?.count) && <SummaryBar sums={sums} canSeeProfit={canSeeProfit} methodName={name} />}
      {!shown ? (
        !error && (
          <p role="status" className="inline-flex items-center gap-2 text-slate">
            <LoaderCircle size={18} aria-hidden="true" className="motion-safe:animate-spin" />
            {t.common.loading}
          </p>
        )
      ) : shown.length === 0 && (rows?.length ?? 0) >= total ? (
        <p className="rounded-card bg-white p-4 text-slate">{tt.empty}</p>
      ) : (
        <>
          {groups.map((g) => {
            const totals = sums?.days.find((d) => d.day === g.day)
            return (
              <section key={g.day} className="flex flex-col gap-2">
                <div className="flex flex-wrap items-center justify-between gap-x-3 gap-y-1">
                  <div>
                    <h2 className="font-bold">
                      <DateText day={g.day} />
                    </h2>
                    {totals && (
                      <p className="text-sm text-slate">
                        <Template text={tt.count} values={{ n: <Num value={totals.operations} /> }} />
                        {' · '}
                        <span className="text-base font-bold text-navy">
                          <Price value={totals.total} />
                        </span>
                        {!!totals.returns && (
                          <span className="font-semibold text-warn-ink">
                            {' · '}
                            {t.returns.total}: <Price value={-totals.returns} />
                          </span>
                        )}
                      </p>
                    )}
                  </div>
                </div>
                <ul className="flex flex-col gap-2">
                  {g.tickets.map((r) => (
                    <TicketCard
                      key={r.id}
                      ticket={r}
                      flag={flags.get(r.id)}
                      canSeeProfit={canSeeProfit}
                      methodName={name}
                      actions={actionsOf(r)}
                      day={recent ? (soldDay(r) === recent.today ? t.group.periods.today : <DateText day={soldDay(r)} />) : undefined}
                    />
                  ))}
                </ul>
              </section>
            )
          })}
          {rows && rows.length < total && (
            <Button type="button" variant="secondary" loading={more} loadingLabel={t.common.loading} className="self-center" onClick={() => void loadMore()}>
              {tt.more} (<Num value={Math.min(TICKETS_PAGE, total - rows.length)} />)
            </Button>
          )}
        </>
      )}
      <BottomSheet open={editing !== null} onClose={() => setEditing(null)} title={t.tickets.changePayment}>
        {editing && (
          <ChangePayment key={editing.id} pharmacyId={pharmacyId} ticket={editing} methods={methods} onDone={() => void changed(editing.id)} />
        )}
      </BottomSheet>
      <BottomSheet open={invoicing !== null} onClose={() => setInvoicing(null)} title={t.invoice.title} wide>
        {invoicing && <InvoiceSheet key={invoicing} pharmacyId={pharmacyId} ticketId={invoicing} canIssue={canIssue} canEditHeader={canEditHeader} />}
      </BottomSheet>
      <BottomSheet open={giving !== null} onClose={() => setGiving(null)} title={giving?.mode === 'cancel' ? t.returns.cancelSale : t.returns.returnItems}>
        {giving && (
          <ReturnForm
            key={`${giving.ticket.id}-${giving.mode}`}
            pharmacyId={pharmacyId}
            ticket={giving.ticket}
            mode={giving.mode}
            methods={methods}
            methodName={name}
            onDone={() => void changed(giving.ticket.id)}
          />
        )}
      </BottomSheet>
      <BottomSheet open={adding !== null} onClose={() => setAdding(null)} title={t.addItem.button}>
        {adding && (
          <AddItemForm
            key={adding.id}
            pharmacyId={pharmacyId}
            ticket={adding}
            onDone={() => {
              setAdding(null)
              void changed(adding.id)
            }}
          />
        )}
      </BottomSheet>
      <BottomSheet open={repricing !== null} onClose={() => setRepricing(null)} title={t.priceChange.button}>
        {repricing && (
          <PriceChangeForm
            key={repricing.id}
            pharmacyId={pharmacyId}
            ticket={repricing}
            onDone={() => {
              setRepricing(null)
              void changed(repricing.id)
            }}
          />
        )}
      </BottomSheet>
    </>
  )
}

/** The payment screen of the sale, on a recorded sale: same total, another split (052). Needs a connection. */
function ChangePayment({
  pharmacyId,
  ticket,
  methods,
  onDone,
}: {
  pharmacyId: string
  ticket: Ticket
  methods: SalePaymentMethod[]
  onDone: () => void
}) {
  const { t } = useI18n()
  const tk = t.tickets
  const online = useOnline()
  const [closed, setClosed] = useState(ticket.day_closed ?? false)
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<string | null>(null)
  // Accepted by the pharmacy, or on the sale already.
  const offered = methods.filter((m) => m.enabled || ticket.payments.some((p) => p.method === m.code))

  const save = async (payments: CartPayment[]) => {
    if (!navigator.onLine) return setError(tk.needsConnection)
    setBusy(true)
    setError(null)
    try {
      await changeSalePayments(pharmacyId, ticket.id, payments, closed)
      onDone()
    } catch (e) {
      // Closed since the list was read: warn, and the next press confirms.
      if ((e as Error).message === 'day_closed_confirm') setClosed(true)
      else {
        const message = proErrorMessage(e, t)
        setError(message === t.pro.errors.network ? tk.needsConnection : message)
      }
      setBusy(false)
    }
  }

  if (offered.length === 0) return <p className="text-slate">{online ? t.common.loading : tk.needsConnection}</p>
  return (
    <div className="flex flex-col gap-3">
      {closed && (
        <p role="alert" className="flex items-start gap-2 rounded-card bg-warn-soft p-3 font-semibold">
          <TriangleAlert size={20} aria-hidden="true" className="mt-0.5 shrink-0 text-warn-ink" />
          {tk.closedWarning}
        </p>
      )}
      {!online && <Alert kind="error">{tk.needsConnection}</Alert>}
      <PaymentStep
        pharmacyId={pharmacyId}
        total={ticket.total}
        methods={offered}
        busy={busy}
        error={error}
        edit={{ payments: ticket.payments, submitLabel: tk.saveChange }}
        onConfirm={(payments) => void save(payments)}
      />
    </div>
  )
}

function TicketCard({
  ticket,
  flag,
  canSeeProfit,
  methodName,
  actions,
  day,
}: {
  ticket: Ticket
  flag?: SaleLocationFlag
  canSeeProfit: boolean
  methodName: (code: string) => string
  /** The log gives the invoice alone: the card is read only. */
  actions: {
    onInvoice: () => void
    onGiveBack?: (mode: 'cancel' | 'return') => void
    onChangePayment?: () => void
    onChangePrice?: () => void
    onAddItem?: () => void
  }
  /** The recent list: the card's day, in plain sight. */
  day?: ReactNode
}) {
  const { t } = useI18n()
  const tt = t.transactions
  const tk = t.tickets
  return (
    <li className="flex flex-col gap-3 rounded-card bg-white p-4">
      {day && <p className="self-start rounded-full bg-navy px-3 py-0.5 text-sm font-bold text-white">{day}</p>}
      <div className="flex flex-wrap items-start justify-between gap-2">
        <div>
          <p className="flex flex-wrap items-baseline gap-x-2 text-2xl font-extrabold">
            <Price value={netTotal(ticket)} />
            {!!ticket.returns?.length && (
              <span className="text-base font-semibold text-slate">
                <span className="sr-only">{t.returns.original}: </span>
                <s>
                  <Price value={ticket.total} />
                </s>
              </span>
            )}
          </p>
          <p className="text-xs text-slate">
            <DateText day={new Date(ticket.sold_at).toISOString().slice(0, 10)} /> · <TimeOfDay iso={ticket.sold_at} />
            {' · '}
            <bdi>{ticket.seller ?? tt.deletedAccount}</bdi>
          </p>
        </div>
        <div className="flex flex-col items-end gap-1">
          <span className="rounded-full bg-mist px-2.5 py-0.5 text-xs font-semibold">{ticket.source === 'sale' ? tt.sale : tt.res}</span>
          <ReturnBadge ticket={ticket} />
          {ticket.discount > 0 && (
            <span className="text-sm font-semibold text-warn-ink">
              {tk.discount}: <Price value={ticket.discount} />
            </span>
          )}
        </div>
      </div>

      {flag && (
        <p className="flex items-center gap-2 rounded-control bg-warn-soft px-3 py-2 text-sm font-semibold">
          <MapPinOff size={16} aria-hidden="true" className="shrink-0 text-warn-ink" />
          <span>
            {t.saleLocation.status[flag.status]}
            {flag.status === 'outside' && flag.distance_m !== null && (
              <>
                {' · '}
                <Distance meters={flag.distance_m} />
              </>
            )}
          </span>
        </p>
      )}

      <ul className="flex flex-col divide-y divide-edge border-y border-edge">
        {ticket.lines.map((l) => (
          <li key={l.sale_id} className="flex flex-col gap-1 py-2">
            <div className="flex items-start justify-between gap-2">
              <p className="min-w-0 font-bold">
                <Num value={l.quantity} /> × <bdi>{l.name}</bdi>
                {l.form && (
                  <span className="font-normal text-slate">
                    {' · '}
                    <bdi>{l.form}</bdi>
                  </span>
                )}
              </p>
              <p className="shrink-0 font-bold">{l.amount === null ? <span className="text-sm text-slate">{tt.noprice}</span> : <Price value={l.amount} />}</p>
            </div>
            <p className="flex flex-wrap gap-x-3 text-sm text-slate">
              {!!l.returned_quantity && (
                <span className="font-semibold text-warn-ink">
                  {t.returns.returned}: <Num value={l.returned_quantity} />
                </span>
              )}
              {l.unit_price !== null && (
                <span>
                  {tk.paid}: <Price value={l.unit_price} />
                </span>
              )}
              {l.list_price !== null && l.list_price !== l.unit_price && (
                <span>
                  {tk.listPrice}:{' '}
                  <s>
                    <Price value={l.list_price} />
                  </s>
                </span>
              )}
              {l.discount !== 0 && (
                <span className="text-warn-ink">
                  {tk.discount}: <Price value={l.discount} />
                </span>
              )}
              {l.price_by && (
                <span>
                  <Template text={tk.editedBy} values={{ name: <bdi>{l.price_by}</bdi> }} />
                </span>
              )}
              {l.expires_on && (
                <span>
                  {tt.expiry}: <ExpiryDate day={l.expires_on} />
                </span>
              )}
              {canSeeProfit && l.profit !== null && (
                <span>
                  {tt.profit}: <Price value={l.profit} />
                </span>
              )}
            </p>
          </li>
        ))}
      </ul>

      {ticket.payments.length > 0 && (
        <p className="flex flex-wrap items-center gap-2 text-sm">
          <span className="text-slate">{tk.payments}:</span>
          {ticket.payments.map((p) => (
            <span key={p.method} className="rounded-full bg-teal-soft px-2.5 py-0.5 font-semibold">
              {methodName(p.method)} <Price value={p.amount} />
              {p.customer && (
                <>
                  {' · '}
                  <bdi>{p.customer}</bdi>
                </>
              )}
              {p.reference && (
                <span className="font-normal text-slate">
                  {' · '}
                  <bdi dir="ltr">{p.reference}</bdi>
                </span>
              )}
            </span>
          ))}
        </p>
      )}
      {ticket.payment_changes?.map((c) => (
        <div key={c.at} className="flex items-start gap-2 text-sm text-slate">
          <History size={16} aria-hidden="true" className="mt-0.5 shrink-0" />
          <div className="min-w-0">
            <p>
              <Template text={tk.changedBy} values={{ name: <bdi>{c.by ?? tt.deletedAccount}</bdi> }} />
              {' · '}
              <DateText day={new Date(c.at).toISOString().slice(0, 10)} /> · <TimeOfDay iso={c.at} />
              {c.closed_day && <span className="font-semibold text-warn-ink"> · {tk.afterClosing}</span>}
            </p>
            {([
              [tk.was, c.old],
              [tk.became, c.new],
            ] as const).map(([label, parts]) => (
              <p key={label} className="flex flex-wrap gap-x-2">
                <span>{label}:</span>
                {parts.map((p) => (
                  <span key={p.method}>
                    {methodName(p.method)} <Price value={p.amount} />
                  </span>
                ))}
              </p>
            ))}
          </div>
        </div>
      ))}
      <AdditionHistory ticket={ticket} />
      <PriceHistory ticket={ticket} />
      {ticket.returns?.map((entry) => (
        <ReturnBlock key={entry.id} entry={entry} methodName={methodName} />
      ))}
      <div className="flex flex-wrap gap-2">
        <Button type="button" variant="secondary" onClick={actions.onInvoice}>
          <Receipt size={18} aria-hidden="true" />
          {t.invoice.get}
        </Button>
        {actions.onChangePayment && ticket.can_change_payment && (
          <Button type="button" variant="secondary" onClick={actions.onChangePayment}>
            <ArrowRightLeft size={18} aria-hidden="true" />
            {tk.changePayment}
          </Button>
        )}
        {actions.onChangePrice && canOfferPriceChange(ticket) && (
          <Button type="button" variant="secondary" onClick={actions.onChangePrice}>
            <Tag size={18} aria-hidden="true" />
            {t.priceChange.button}
          </Button>
        )}
        {actions.onAddItem && ticket.additions !== undefined && canOfferPriceChange(ticket) && (
          <Button type="button" variant="secondary" onClick={actions.onAddItem}>
            <PackagePlus size={18} aria-hidden="true" />
            {t.addItem.button}
          </Button>
        )}
        {actions.onGiveBack && ticket.can_return && (
          <>
            <Button type="button" variant="secondary" onClick={() => actions.onGiveBack?.('cancel')}>
              <Ban size={18} aria-hidden="true" />
              {t.returns.cancelSale}
            </Button>
            <Button type="button" variant="secondary" onClick={() => actions.onGiveBack?.('return')}>
              <Undo2 size={18} aria-hidden="true" />
              {t.returns.returnItems}
            </Button>
          </>
        )}
      </div>
    </li>
  )
}

/** Two bands on a phone: the figures, then the methods on one line that scrolls sideways. */
function SummaryBar({ sums, canSeeProfit, methodName }: { sums: SalesLogTotals; canSeeProfit: boolean; methodName: (code: string) => string }) {
  const { t } = useI18n()
  const tt = t.transactions
  const parts = [
    ...sums.methods.map((m) => ({ code: m.method, label: methodName(m.method), amount: m.amount })),
    { code: '', label: t.till.unrecorded, amount: sums.unrecorded },
  ].filter((p) => p.amount > 0)
  return (
    <section aria-label={tt.summary} className="flex flex-col gap-2 rounded-card border border-edge bg-white p-3">
      <div className="flex items-center justify-between gap-3">
        <p className="text-2xl font-extrabold sm:text-3xl">
          <span className="sr-only">{t.till.total}: </span>
          <Price value={sums.total} />
        </p>
        <div className="flex flex-col items-end text-sm sm:flex-row sm:gap-4">
          <p className="flex gap-2 font-bold">
            <span>
              <Template text={tt.salesCount} values={{ n: <Num value={sums.sales} /> }} />
            </span>
            {sums.reservations > 0 && (
              <span>
                <Template text={tt.reservationsCount} values={{ n: <Num value={sums.reservations} /> }} />
              </span>
            )}
          </p>
          <p className="flex flex-wrap justify-end gap-x-3 text-slate">
            <span>
              {t.tickets.discount}: <Price value={sums.discounts} />
            </span>
            {!!sums.returns?.amount && (
              <span className="font-semibold text-warn-ink">
                {t.returns.total}: <Price value={-sums.returns.amount} />
              </span>
            )}
            {canSeeProfit && sums.profit !== null && (
              <span className="font-bold text-teal-dark">
                {tt.profit}: <Price value={sums.profit} />
              </span>
            )}
          </p>
        </div>
      </div>
      {sums.matched && <Matched matched={sums.matched} canSeeProfit={canSeeProfit} />}
      {parts.length > 0 && (
        <ul aria-label={t.till.byMethod} className="flex gap-2 overflow-x-auto">
          {parts.map((p) => (
            <li key={p.code} className={`shrink-0 rounded-full px-3 py-1 text-sm font-semibold whitespace-nowrap ${methodTone(p.code)}`}>
              {p.label} <Price value={p.amount} />
            </li>
          ))}
        </ul>
      )}
    </section>
  )
}

/** What was sold of the searched medicine alone: the figures above count its sales whole. */
function Matched({ matched, canSeeProfit }: { matched: NonNullable<SalesLogTotals['matched']>; canSeeProfit: boolean }) {
  const { t } = useI18n()
  const tt = t.transactions
  return (
    <p className="rounded-control bg-mist px-3 py-2 text-sm font-semibold">
      {matched.medicines > 1 ? <Template text={tt.matchedMany} values={{ n: <Num value={matched.medicines} /> }} /> : tt.matchedOne}{' '}
      <Plural n={matched.boxes} forms={t.stats.boxesCount} />
      {' · '}
      <Price value={matched.amount} />
      {canSeeProfit && matched.profit !== null && (
        <span className="text-teal-dark">
          {' · '}
          {tt.profit}: <Price value={matched.profit} />
        </span>
      )}
    </p>
  )
}
