import { Archive, ArchiveRestore, Banknote, LoaderCircle, Pencil, Plus, ScrollText, Search, Trash2, TriangleAlert, UsersRound } from 'lucide-react'
import { useCallback, useEffect, useState } from 'react'
import { Link, Navigate } from 'react-router'
import { Alert, Button } from '../../components/Form'
import { Money, Phone } from '../../components/Numbers'
import { BottomSheet } from '../../components/ui/BottomSheet'
import { archiveCustomer, deleteCustomer, getCustomers, isManagerRole, type Customer } from '../../data'
import { useI18n } from '../../i18n/context'
import { fold } from '../../lib/search'
import { proErrorMessage } from '../../pro/errors'
import { useMembership } from '../../pro/membership'
import { CustomerForm } from '../../pro/parties/CustomerForm'
import { CustomerPaymentForm } from '../../pro/parties/CustomerPaymentForm'
import { FinanceTabs } from '../../pro/FinanceTabs'
import { ProPage } from '../../pro/ProPage'

const action = 'inline-flex min-h-10 items-center gap-1.5 rounded-control border border-edge bg-white px-3 text-sm font-bold hover:bg-mist'

/** /pro/customers — who buys on credit, and what each owes. */
export default function CustomersPage() {
  const { t } = useI18n()
  const { membership, loading } = useMembership()
  if (loading) return null
  if (!membership || membership.status !== 'active') return <Navigate to="/pro" replace />
  return (
    <ProPage title={t.parties.customers} subtitle={<bdi>{membership.pharmacy.name}</bdi>} icon={UsersRound} back={membership.role === 'worker' ? '/pro' : '/pro/money'}>
      <FinanceTabs />
      <List
        key={membership.pharmacy_id}
        pharmacyId={membership.pharmacy_id}
        manager={isManagerRole(membership.role)}
        readOnly={membership.role === 'viewer'}
      />
    </ProPage>
  )
}

type Sheet = { kind: 'edit'; customer: Customer | null } | { kind: 'pay'; customer: Customer } | { kind: 'delete'; customer: Customer }

function List({ pharmacyId, manager, readOnly }: { pharmacyId: string; manager: boolean; readOnly: boolean }) {
  const { t } = useI18n()
  const tp = t.parties
  const [customers, setCustomers] = useState<Customer[] | null>(null)
  const [query, setQuery] = useState('')
  const [archived, setArchived] = useState(false)
  const [sheet, setSheet] = useState<Sheet | null>(null)
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<string | null>(null)

  const load = useCallback(async () => {
    try {
      setCustomers(await getCustomers(pharmacyId))
    } catch (e) {
      setError(proErrorMessage(e, t))
    }
  }, [pharmacyId, t])

  useEffect(() => {
    void load()
  }, [load])

  const run = async (change: () => Promise<void>) => {
    setBusy(true)
    setError(null)
    try {
      await change()
      setSheet(null)
      await load()
    } catch (e) {
      setSheet(null)
      setError(proErrorMessage(e, t))
    }
    setBusy(false)
  }

  const done = () => {
    setSheet(null)
    void load()
  }

  if (!customers) {
    return error ? (
      <Alert kind="error">{error}</Alert>
    ) : (
      <p role="status" className="inline-flex items-center gap-2 text-slate">
        <LoaderCircle size={18} aria-hidden="true" className="motion-safe:animate-spin" />
        {t.common.loading}
      </p>
    )
  }

  const needle = fold(query.trim())
  const shown = customers.filter((c) => c.archived === archived && (!needle || fold(`${c.name} ${c.phone ?? ''}`).includes(needle)))
  const owed = customers.reduce((sum, c) => sum + Math.max(0, c.balance), 0)

  return (
    <div className="fields-clear contents">
      <p className="flex flex-wrap justify-between gap-2 rounded-card bg-navy p-4 font-display text-xl font-extrabold text-white">
        <span>{tp.totalOwed}</span>
        <span className="text-lime">
          <Money value={Math.round(owed * 100) / 100} />
        </span>
      </p>
      <div className="flex flex-wrap gap-2">
        <div className="relative min-w-52 flex-1">
          <Search size={20} aria-hidden="true" className="pointer-events-none absolute inset-y-0 start-3 my-auto text-teal-dark" />
          <input
            type="search"
            value={query}
            onChange={(e) => setQuery(e.target.value)}
            placeholder={tp.search}
            aria-label={tp.search}
            className="search-prominent h-12 w-full rounded-control border-2 border-teal bg-white ps-10 pe-3 text-navy placeholder:text-slate"
          />
        </div>
        {!readOnly && (
          <Button type="button" onClick={() => setSheet({ kind: 'edit', customer: null })}>
            <Plus size={20} aria-hidden="true" />
            {tp.newCustomer}
          </Button>
        )}
      </div>
      {customers.some((c) => c.archived) && (
        <button
          type="button"
          aria-pressed={archived}
          onClick={() => setArchived((a) => !a)}
          className={`${action} self-start aria-pressed:border-navy aria-pressed:bg-navy aria-pressed:text-white`}
        >
          <Archive size={16} aria-hidden="true" />
          {tp.archived}
        </button>
      )}
      {error && <Alert kind="error">{error}</Alert>}
      {shown.length === 0 ? (
        <p className="rounded-card border border-dashed border-edge bg-white p-4 text-slate">{needle ? tp.noMatch : tp.none}</p>
      ) : (
        <ul className="mb-4 grid gap-3 lg:grid-cols-2">
          {shown.map((c) => (
            <li key={c.id} className="flex flex-col gap-2 rounded-card border border-edge bg-white p-4">
              <div className="flex items-start justify-between gap-3">
                <div className="min-w-0">
                  <p className="font-bold break-words">
                    <bdi>{c.name}</bdi>
                  </p>
                  <p className="text-sm text-slate">{tp.kinds[c.kind]}</p>
                  {c.phone && (
                    <a href={`tel:${c.phone.replace(/\s/g, '')}`} className="text-sm text-teal-dark underline">
                      <Phone value={c.phone} />
                    </a>
                  )}
                  {c.note && <p className="text-sm break-words text-slate">{c.note}</p>}
                </div>
                <p className="shrink-0 text-end">
                  <span className="block text-xs text-slate">{tp.owes}</span>
                  <span className={`font-extrabold ${c.balance > 0 ? 'text-warn-ink' : ''}`}>
                    <Money value={c.balance} />
                  </span>
                  {c.credit_limit !== null && (
                    <span className="block text-xs text-slate">
                      {tp.limitLabel}: <Money value={c.credit_limit} />
                    </span>
                  )}
                </p>
              </div>
              {c.credit_limit !== null && c.balance > c.credit_limit && (
                <p className="flex items-center gap-1.5 text-sm font-semibold text-danger">
                  <TriangleAlert size={16} aria-hidden="true" />
                  {tp.overLimit}
                </p>
              )}
              {!c.has_opening && !!c.gti_lines && (
                <p className="flex items-start gap-1.5 rounded-control bg-warn-soft p-2 text-sm font-semibold">
                  <TriangleAlert size={16} aria-hidden="true" className="mt-0.5 shrink-0 text-warn-ink" />
                  {tp.needsOpening}
                </p>
              )}
              <div className="flex flex-wrap gap-2">
                <Link to={`/pro/customers/${c.id}`} className={action}>
                  <ScrollText size={16} aria-hidden="true" />
                  {tp.statement}
                </Link>
                {!readOnly && c.balance > 0 && (
                  <button type="button" onClick={() => setSheet({ kind: 'pay', customer: c })} className={action}>
                    <Banknote size={16} aria-hidden="true" />
                    {tp.pay}
                  </button>
                )}
                {manager && (
                  <>
                    <button type="button" onClick={() => setSheet({ kind: 'edit', customer: c })} className={action}>
                      <Pencil size={16} aria-hidden="true" />
                      {t.purchases.edit}
                    </button>
                    <button type="button" disabled={busy} onClick={() => void run(() => archiveCustomer(pharmacyId, c.id, !c.archived))} className={action}>
                      {c.archived ? <ArchiveRestore size={16} aria-hidden="true" /> : <Archive size={16} aria-hidden="true" />}
                      {c.archived ? tp.restore : tp.archive}
                    </button>
                    {c.moves === 0 && !c.gti_lines && (
                      <button type="button" onClick={() => setSheet({ kind: 'delete', customer: c })} className={`${action} text-danger`}>
                        <Trash2 size={16} aria-hidden="true" />
                        {tp.remove}
                      </button>
                    )}
                  </>
                )}
              </div>
            </li>
          ))}
        </ul>
      )}

      <BottomSheet
        open={sheet !== null}
        onClose={() => setSheet(null)}
        title={sheet?.kind === 'pay' ? tp.payTitle : sheet?.kind === 'delete' ? tp.remove : sheet?.customer ? tp.editCustomer : tp.newCustomer}
      >
        {sheet?.kind === 'edit' && <CustomerForm pharmacyId={pharmacyId} customer={sheet.customer} onSaved={done} />}
        {sheet?.kind === 'pay' && <CustomerPaymentForm pharmacyId={pharmacyId} customerId={sheet.customer.id} due={sheet.customer.balance} onPaid={done} />}
        {sheet?.kind === 'delete' && (
          <div className="flex flex-col gap-3">
            <p>
              {tp.removeText} <bdi className="font-bold">{sheet.customer.name}</bdi>
            </p>
            <Button type="button" variant="danger" loading={busy} onClick={() => void run(() => deleteCustomer(pharmacyId, sheet.customer.id))}>
              {tp.remove}
            </Button>
          </div>
        )}
      </BottomSheet>
    </div>
  )
}
