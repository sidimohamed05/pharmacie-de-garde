import { Archive, ArchiveRestore, Banknote, FileSpreadsheet, LoaderCircle, Pencil, Plus, Receipt, ScrollText, Search, Trash2, TriangleAlert, Truck } from 'lucide-react'
import { useCallback, useEffect, useState } from 'react'
import { Link, Navigate } from 'react-router'
import { Alert, Button } from '../../components/Form'
import { DateText, Money, Phone } from '../../components/Numbers'
import { Plural } from '../../components/Template'
import { BottomSheet } from '../../components/ui/BottomSheet'
import { archiveSupplier, deleteSupplier, getPurchaseRights, getSuppliers, type PurchaseRights, type Supplier } from '../../data'
import { useI18n } from '../../i18n/context'
import { fold } from '../../lib/search'
import { proErrorMessage } from '../../pro/errors'
import { StockTabs } from '../../pro/HubTabs'
import { StockInButton } from '../../pro/StockInButton'
import { useMembership } from '../../pro/membership'
import { ProPage } from '../../pro/ProPage'
import { AddSupplier } from '../../pro/purchases/AddSupplier'
import { DirectoryDetails } from '../../pro/purchases/DirectoryDetails'
import { ImportAccounts } from '../../pro/purchases/ImportAccounts'
import { PaymentForm } from '../../pro/purchases/PaymentForm'
import { SupplierForm } from '../../pro/purchases/SupplierForm'

const action = 'inline-flex min-h-10 items-center gap-1.5 rounded-control border border-edge bg-white px-3 text-sm font-bold hover:bg-mist'

/** /pro/suppliers — the pharmacy's suppliers, what was bought from each and what is owed. */
export default function SuppliersPage() {
  const { t } = useI18n()
  const { membership, loading } = useMembership()
  if (loading) return null
  if (!membership || membership.status !== 'active') return <Navigate to="/pro" replace />
  return (
    <ProPage title={t.purchases.suppliers} subtitle={<bdi>{membership.pharmacy.name}</bdi>} icon={Truck} back="/pro" actions={<StockInButton />}>
      <StockTabs />
      <List key={membership.pharmacy_id} pharmacyId={membership.pharmacy_id} />
    </ProPage>
  )
}

type Sheet = { kind: 'add' } | { kind: 'import' } | { kind: 'edit'; supplier: Supplier } | { kind: 'pay'; supplier: Supplier } | { kind: 'delete'; supplier: Supplier }

function List({ pharmacyId }: { pharmacyId: string }) {
  const { t } = useI18n()
  const tp = t.purchases
  const [data, setData] = useState<{ rights: PurchaseRights; suppliers: Supplier[] } | null>(null)
  const [query, setQuery] = useState('')
  const [archived, setArchived] = useState(false)
  const [sheet, setSheet] = useState<Sheet | null>(null)
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<string | null>(null)

  const load = useCallback(async () => {
    try {
      const [rights, suppliers] = await Promise.all([getPurchaseRights(pharmacyId), getSuppliers(pharmacyId)])
      setData({ rights, suppliers })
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

  const { rights } = data
  const needle = fold(query.trim())
  const hasArchived = data.suppliers.some((s) => s.archived)
  const shown = data.suppliers.filter(
    (s) => s.archived === archived && (!needle || fold([s.name, s.phone, ...s.other_phones, s.rep_name, s.customer_no].join(' ')).includes(needle)),
  )
  // As party_summary does: a supplier in credit does not reduce what is owed to the others.
  const debt = data.suppliers.reduce((sum, s) => sum + Math.max(0, s.debt ?? 0), 0)

  return (
    <div className="fields-clear contents">
      {rights.sees_money && (
        <p className="flex flex-wrap justify-between gap-2 rounded-card bg-navy p-4 font-display text-xl font-extrabold text-white">
          <span>{tp.totalDebt}</span>
          <span className="text-lime">
            <Money value={Math.round(debt * 100) / 100} />
          </span>
        </p>
      )}
      <div className="flex flex-wrap gap-2">
        <div className="relative min-w-52 flex-1">
          <Search size={20} aria-hidden="true" className="pointer-events-none absolute inset-y-0 start-3 my-auto text-teal-dark" />
          <input
            type="search"
            value={query}
            onChange={(e) => setQuery(e.target.value)}
            placeholder={tp.searchSupplier}
            aria-label={tp.searchSupplier}
            className="h-12 w-full rounded-control border-2 border-teal bg-white ps-10 pe-3 text-navy placeholder:text-slate"
          />
        </div>
        {rights.can_write && (
          <Button type="button" onClick={() => setSheet({ kind: 'add' })}>
            <Plus size={20} aria-hidden="true" />
            {tp.newSupplier}
          </Button>
        )}
      </div>
      <div className="flex flex-wrap gap-2">
        <Link to="/pro/purchases" className={action}>
          <Receipt size={16} aria-hidden="true" />
          {tp.title}
        </Link>
        {rights.can_manage && rights.can_write && (
          <button type="button" onClick={() => setSheet({ kind: 'import' })} className={action}>
            <FileSpreadsheet size={16} aria-hidden="true" />
            {t.directory.importTitle}
          </button>
        )}
        {hasArchived && (
          <button type="button" aria-pressed={archived} onClick={() => setArchived((a) => !a)} className={`${action} aria-pressed:border-navy aria-pressed:bg-navy aria-pressed:text-white`}>
            <Archive size={16} aria-hidden="true" />
            {tp.archived}
          </button>
        )}
      </div>
      {error && <Alert kind="error">{error}</Alert>}
      {shown.length === 0 ? (
        <p className="rounded-card border border-dashed border-edge bg-white p-4 text-slate">{needle ? tp.noMatch : tp.noSuppliers}</p>
      ) : (
        <ul className="mb-4 grid gap-3 lg:grid-cols-2">
          {shown.map((s) => (
            <li key={s.id} className="flex flex-col gap-2 rounded-card border border-edge bg-white p-4">
              <div className="flex items-start justify-between gap-3">
                <div className="min-w-0">
                  <p className="font-bold break-words">
                    <bdi>{s.name}</bdi>
                  </p>
                  <p className="flex flex-wrap gap-x-3">
                    {[s.phone, ...s.other_phones].map(
                      (phone) =>
                        phone && (
                          <a key={phone} href={`tel:${phone.replace(/\s/g, '')}`} className="text-sm text-teal-dark underline">
                            <Phone value={phone} />
                          </a>
                        ),
                    )}
                  </p>
                  {s.customer_no && (
                    <p className="text-sm text-slate">
                      {tp.customerNo}: <bdi dir="ltr">{s.customer_no}</bdi>
                    </p>
                  )}
                  {s.rep_name && (
                    <p className="text-sm break-words text-slate">
                      {tp.repName}: <bdi>{s.rep_name}</bdi>
                    </p>
                  )}
                  <p className="text-sm text-slate">
                    {tp.defaultTerms}: {tp.termsNames[s.terms]}
                    {s.terms === 'credit' && s.credit_days && (
                      <>
                        {' · '}
                        <Plural n={s.credit_days} forms={tp.days} />
                      </>
                    )}
                  </p>
                  {[s.address, s.bank_account, s.note].filter(Boolean).map((line) => (
                    <p key={line} className="text-sm break-words text-slate">
                      <bdi>{line}</bdi>
                    </p>
                  ))}
                  <DirectoryDetails supplier={s} />
                </div>
                {s.debt !== null && (
                  <p className="shrink-0 text-end">
                    <span className="block text-xs text-slate">{tp.owed}</span>
                    <span className={`font-extrabold ${s.debt > 0 ? 'text-warn-ink' : ''}`}>
                      <Money value={s.debt} />
                    </span>
                  </p>
                )}
              </div>
              {s.has_opening === false && !!s.gti_lines && s.debt !== null && (
                <p className="flex items-start gap-1.5 rounded-control bg-warn-soft p-2 text-sm font-semibold">
                  <TriangleAlert size={16} aria-hidden="true" className="mt-0.5 shrink-0 text-warn-ink" />
                  {t.parties.needsOpening}
                </p>
              )}
              <p className="text-sm text-slate">
                <Plural n={s.invoices} forms={tp.invoices} />
                {s.purchases_total !== null && (
                  <>
                    {' · '}
                    {tp.purchasesTotal}: <Money value={s.purchases_total} />
                  </>
                )}
              </p>
              {s.last_invoice && (
                <p className="text-sm text-slate">
                  {tp.lastInvoice}:{' '}
                  <Link to={`/pro/purchases/${s.last_invoice.id}`} className="font-semibold text-teal-dark underline">
                    <bdi dir="ltr">{s.last_invoice.ref}</bdi>
                  </Link>{' '}
                  · <DateText day={s.last_invoice.date} />
                </p>
              )}
              <div className="flex flex-wrap gap-2">
                {rights.sees_money && (
                  <Link to={`/pro/suppliers/${s.id}`} className={action}>
                    <ScrollText size={16} aria-hidden="true" />
                    {tp.statement}
                  </Link>
                )}
                <Link to={`/pro/purchases?supplier=${s.id}`} className={action}>
                  <Receipt size={16} aria-hidden="true" />
                  {tp.hisInvoices}
                </Link>
                {rights.can_manage && rights.can_write && (
                  <>
                    {!!s.debt && (
                      <button type="button" onClick={() => setSheet({ kind: 'pay', supplier: s })} className={action}>
                        <Banknote size={16} aria-hidden="true" />
                        {tp.pay}
                      </button>
                    )}
                    <button type="button" onClick={() => setSheet({ kind: 'edit', supplier: s })} className={action}>
                      <Pencil size={16} aria-hidden="true" />
                      {tp.edit}
                    </button>
                    <button type="button" disabled={busy} onClick={() => void run(() => archiveSupplier(pharmacyId, s.id, !s.archived))} className={action}>
                      {s.archived ? <ArchiveRestore size={16} aria-hidden="true" /> : <Archive size={16} aria-hidden="true" />}
                      {s.archived ? tp.restore : tp.archive}
                    </button>
                    {s.invoices === 0 && !s.gti_lines && (
                      <button type="button" onClick={() => setSheet({ kind: 'delete', supplier: s })} className={`${action} text-danger`}>
                        <Trash2 size={16} aria-hidden="true" />
                        {tp.delete}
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
        title={
          sheet?.kind === 'pay' ? tp.pay : sheet?.kind === 'delete' ? tp.delete : sheet?.kind === 'edit' ? tp.edit : sheet?.kind === 'import' ? t.directory.importTitle : tp.newSupplier
        }
      >
        {sheet?.kind === 'add' && (
          <AddSupplier
            pharmacyId={pharmacyId}
            canSetOpening={rights.can_manage}
            onFromDirectory={async (id) => {
              // Straight to the pharmacy's own data: customer number, terms, representative, opening balance.
              const suppliers = await getSuppliers(pharmacyId)
              setData({ rights, suppliers })
              const added = suppliers.find((s) => s.id === id)
              setSheet(added ? { kind: 'edit', supplier: added } : null)
            }}
            onCreated={() => {
              setSheet(null)
              void load()
            }}
          />
        )}
        {sheet?.kind === 'import' && (
          <ImportAccounts
            pharmacyId={pharmacyId}
            onDone={() => {
              setSheet(null)
              void load()
            }}
          />
        )}
        {sheet?.kind === 'edit' && (
          <SupplierForm
            pharmacyId={pharmacyId}
            supplier={sheet.supplier}
            canSetOpening={rights.can_manage}
            onSaved={() => {
              setSheet(null)
              void load()
            }}
          />
        )}
        {sheet?.kind === 'pay' && (
          <PaymentForm
            pharmacyId={pharmacyId}
            supplierId={sheet.supplier.id}
            due={sheet.supplier.debt ?? 0}
            onPaid={() => {
              setSheet(null)
              void load()
            }}
          />
        )}
        {sheet?.kind === 'delete' && (
          <div className="flex flex-col gap-3">
            <p>
              {tp.deleteSupplierText} <bdi className="font-bold">{sheet.supplier.name}</bdi>
            </p>
            <Button type="button" variant="danger" loading={busy} onClick={() => void run(() => deleteSupplier(pharmacyId, sheet.supplier.id))}>
              {tp.delete}
            </Button>
          </div>
        )}
      </BottomSheet>
    </div>
  )
}
