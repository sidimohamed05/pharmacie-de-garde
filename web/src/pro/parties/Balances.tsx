import { Archive, Banknote, History, LoaderCircle, Plus, ScrollText, TriangleAlert } from 'lucide-react'
import { useCallback, useEffect, useState, type ReactNode } from 'react'
import { Link } from 'react-router'
import { Alert, Button } from '../../components/Form'
import { Money } from '../../components/Numbers'
import { BottomSheet } from '../../components/ui/BottomSheet'
import {
  getCustomers,
  getPartySummary,
  getPurchaseRights,
  getSuppliers,
  setCustomerOpening,
  setSupplierOpening,
  type Customer,
  type PartySummary,
  type PurchaseRights,
  type Supplier,
} from '../../data'
import { useI18n } from '../../i18n/context'
import { proErrorMessage } from '../errors'
import { AddSupplier } from '../purchases/AddSupplier'
import { PaymentForm } from '../purchases/PaymentForm'
import { SupplierForm } from '../purchases/SupplierForm'
import { CustomerForm } from './CustomerForm'
import { CustomerPaymentForm } from './CustomerPaymentForm'
import { OpeningForm } from './OpeningForm'

const action = 'inline-flex min-h-10 items-center gap-1.5 rounded-control border border-edge bg-white px-3 text-sm font-bold hover:bg-mist'

type Sheet =
  | { kind: 'addSupplier' }
  | { kind: 'editSupplier'; supplier: Supplier }
  | { kind: 'paySupplier'; supplier: Supplier }
  | { kind: 'openingSupplier'; supplier: Supplier }
  | { kind: 'addCustomer' }
  | { kind: 'payCustomer'; customer: Customer }
  | { kind: 'openingCustomer'; customer: Customer }

type Data = { summary: PartySummary; rights: PurchaseRights; suppliers: Supplier[]; customers: Customer[] }

/** An archived party stays in the list while something is owed: it is part of the total. */
const listed = (archived: boolean, balance: number) => !archived || balance !== 0

/**
 * /pro/money, « balances » tab: every supplier and customer with what is owed. The totals are those of
 * party_summary (a party in credit counts as 0, it does not reduce what is owed to or by the others).
 * `manager`: owner / co-owner. `readOnly`: viewer.
 */
export function Balances({ pharmacyId, manager, readOnly }: { pharmacyId: string; manager: boolean; readOnly: boolean }) {
  const { t } = useI18n()
  const tp = t.purchases
  const tc = t.parties
  const tb = t.parties.balances
  const [data, setData] = useState<Data | null>(null)
  const [sheet, setSheet] = useState<Sheet | null>(null)
  const [error, setError] = useState<string | null>(null)

  const load = useCallback(async () => {
    try {
      const [summary, rights, suppliers, customers] = await Promise.all([
        getPartySummary(pharmacyId),
        getPurchaseRights(pharmacyId),
        getSuppliers(pharmacyId),
        getCustomers(pharmacyId),
      ])
      setData({ summary, rights, suppliers, customers })
      setError(null)
    } catch (e) {
      setError(proErrorMessage(e, t))
    }
  }, [pharmacyId, t])

  useEffect(() => {
    void load()
  }, [load])

  const done = () => {
    setSheet(null)
    void load()
  }

  if (!data) {
    return error ? (
      <Alert kind="error">{error}</Alert>
    ) : (
      <p role="status" className="inline-flex items-center gap-2 text-slate">
        <LoaderCircle size={18} aria-hidden="true" className="motion-safe:animate-spin" />
        {t.common.loading}
      </p>
    )
  }

  const { summary, rights } = data
  const writesSuppliers = rights.can_manage && rights.can_write
  const suppliers = data.suppliers
    .filter((s) => listed(s.archived, s.debt ?? 0))
    .sort((a, b) => (b.debt ?? 0) - (a.debt ?? 0) || a.name.localeCompare(b.name))
  const customers = data.customers
    .filter((c) => listed(c.archived, c.balance))
    .sort((a, b) => b.balance - a.balance || a.name.localeCompare(b.name))

  const title = {
    addSupplier: tp.newSupplier,
    editSupplier: tp.edit,
    paySupplier: tp.pay,
    openingSupplier: tc.opening,
    addCustomer: tc.newCustomer,
    payCustomer: tc.payTitle,
    openingCustomer: tc.opening,
  }

  return (
    <div className="fields-clear contents">
      {error && <Alert kind="error">{error}</Alert>}
      <div className="mb-4 grid items-start gap-4 lg:grid-cols-2">
        <Section
          title={tb.suppliers}
          total={summary.owed_suppliers}
          empty={tp.noSuppliers}
          manage={{ label: tb.manageSuppliers, to: '/pro/suppliers' }}
          add={writesSuppliers && { label: tp.newSupplier, onClick: () => setSheet({ kind: 'addSupplier' }) }}
        >
          {suppliers.map((s) => (
            <Row
              key={s.id}
              name={s.name}
              balance={s.debt}
              archived={s.archived}
              needsOpening={s.has_opening === false && !!s.gti_lines}
              statement={`/pro/suppliers/${s.id}`}
              onPay={writesSuppliers && (s.debt ?? 0) > 0 ? { label: tp.pay, onClick: () => setSheet({ kind: 'paySupplier', supplier: s }) } : null}
              onOpening={writesSuppliers ? () => setSheet({ kind: 'openingSupplier', supplier: s }) : null}
            />
          ))}
        </Section>
        <Section
          title={tb.customers}
          total={summary.owed_by_customers}
          empty={tc.none}
          manage={{ label: tb.manageCustomers, to: '/pro/customers' }}
          add={!readOnly && { label: tc.newCustomer, onClick: () => setSheet({ kind: 'addCustomer' }) }}
        >
          {customers.map((c) => (
            <Row
              key={c.id}
              name={c.name}
              balance={c.balance}
              archived={c.archived}
              needsOpening={!c.has_opening && !!c.gti_lines}
              statement={`/pro/customers/${c.id}`}
              onPay={!readOnly && c.balance > 0 ? { label: tc.pay, onClick: () => setSheet({ kind: 'payCustomer', customer: c }) } : null}
              onOpening={manager ? () => setSheet({ kind: 'openingCustomer', customer: c }) : null}
            />
          ))}
        </Section>
      </div>

      <BottomSheet open={sheet !== null} onClose={() => setSheet(null)} title={sheet ? title[sheet.kind] : ''}>
        {sheet?.kind === 'addSupplier' && (
          <AddSupplier
            pharmacyId={pharmacyId}
            canSetOpening={rights.can_manage}
            onFromDirectory={async (id) => {
              // As on /pro/suppliers: straight to the pharmacy's own data of the added supplier.
              const added = (await getSuppliers(pharmacyId)).find((s) => s.id === id)
              void load()
              setSheet(added ? { kind: 'editSupplier', supplier: added } : null)
            }}
            onCreated={done}
          />
        )}
        {sheet?.kind === 'editSupplier' && (
          <SupplierForm pharmacyId={pharmacyId} supplier={sheet.supplier} canSetOpening={rights.can_manage} onSaved={done} />
        )}
        {sheet?.kind === 'paySupplier' && (
          <PaymentForm pharmacyId={pharmacyId} supplierId={sheet.supplier.id} due={sheet.supplier.debt ?? 0} onPaid={done} />
        )}
        {sheet?.kind === 'openingSupplier' && (
          <OpeningForm
            key={sheet.supplier.id}
            hint={tc.openingSupplierHint}
            amount={sheet.supplier.has_opening || sheet.supplier.opening_balance ? sheet.supplier.opening_balance : null}
            date={sheet.supplier.opening_date}
            onSave={async (amount, date) => {
              await setSupplierOpening(pharmacyId, sheet.supplier.id, amount, date)
              done()
            }}
          />
        )}
        {sheet?.kind === 'addCustomer' && <CustomerForm pharmacyId={pharmacyId} customer={null} onSaved={done} />}
        {sheet?.kind === 'payCustomer' && (
          <CustomerPaymentForm pharmacyId={pharmacyId} customerId={sheet.customer.id} due={sheet.customer.balance} onPaid={done} />
        )}
        {sheet?.kind === 'openingCustomer' && (
          <OpeningForm
            key={sheet.customer.id}
            hint={tc.openingCustomerHint}
            amount={sheet.customer.has_opening || sheet.customer.opening_balance ? sheet.customer.opening_balance : null}
            date={sheet.customer.opening_date}
            onSave={async (amount, date) => {
              await setCustomerOpening(pharmacyId, sheet.customer.id, amount, date)
              done()
            }}
          />
        )}
      </BottomSheet>
    </div>
  )
}

function Section({
  title,
  total,
  empty,
  add,
  manage,
  children,
}: {
  title: string
  total: number
  empty: string
  add: { label: string; onClick: () => void } | false
  /** The party's own page: search, edit, archive, delete. */
  manage: { label: string; to: string }
  children: ReactNode[]
}) {
  const { t } = useI18n()
  return (
    <section className="flex min-w-0 flex-col gap-2">
      <div className="rounded-card bg-navy p-4 text-white">
        <h2 className="font-bold">{title}</h2>
        <p className="flex flex-wrap items-baseline justify-between gap-2">
          <span className="text-sm text-on-navy-muted">{t.parties.balances.total}</span>
          <span className="font-display text-2xl font-extrabold text-lime">
            <Money value={total} />
          </span>
        </p>
      </div>
      <div className="flex flex-wrap gap-2">
        {add && (
          <Button type="button" onClick={add.onClick}>
            <Plus size={20} aria-hidden="true" />
            {add.label}
          </Button>
        )}
        <Link to={manage.to} className={action}>
          {manage.label}
        </Link>
      </div>
      {children.length === 0 ? (
        <p className="rounded-card border border-dashed border-edge bg-white p-4 text-slate">{empty}</p>
      ) : (
        <ul className="flex flex-col gap-2">{children}</ul>
      )}
    </section>
  )
}

function Row({
  name,
  balance,
  archived,
  needsOpening,
  statement,
  onPay,
  onOpening,
}: {
  name: string
  balance: number | null
  archived: boolean
  needsOpening: boolean
  statement: string
  onPay: { label: string; onClick: () => void } | null
  onOpening: (() => void) | null
}) {
  const { t } = useI18n()
  return (
    <li className="flex flex-col gap-2 rounded-card border border-edge bg-white p-3">
      <p className="flex items-baseline justify-between gap-3">
        <bdi className="min-w-0 font-bold break-words">{name}</bdi>
        <span className={`shrink-0 font-extrabold ${(balance ?? 0) > 0 ? 'text-warn-ink' : ''}`}>
          {balance === null ? '—' : <Money value={balance} />}
        </span>
      </p>
      {archived && (
        <p className="flex items-center gap-1.5 text-sm text-slate">
          <Archive size={14} aria-hidden="true" />
          {t.parties.balances.archived}
        </p>
      )}
      {balance !== null && balance < 0 && <p className="text-sm font-semibold text-slate">{t.parties.balances.negative}</p>}
      {needsOpening && (
        <p className="flex items-start gap-1.5 rounded-control bg-warn-soft p-2 text-sm font-semibold">
          <TriangleAlert size={16} aria-hidden="true" className="mt-0.5 shrink-0 text-warn-ink" />
          {t.parties.needsOpening}
        </p>
      )}
      <div className="flex flex-wrap gap-2">
        <Link to={statement} className={action}>
          <ScrollText size={16} aria-hidden="true" />
          {t.parties.statement}
        </Link>
        {onPay && (
          <button type="button" onClick={onPay.onClick} className={action}>
            <Banknote size={16} aria-hidden="true" />
            {onPay.label}
          </button>
        )}
        {onOpening && (
          <button type="button" onClick={onOpening} className={action}>
            <History size={16} aria-hidden="true" />
            {t.parties.setOpening}
          </button>
        )}
      </div>
    </li>
  )
}
