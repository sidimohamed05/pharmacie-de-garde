import { LoaderCircle, Plus, ShoppingCart, Truck } from 'lucide-react'
import { useEffect, useState } from 'react'
import { Link, Navigate, useSearchParams } from 'react-router'
import { Alert, Button } from '../../components/Form'
import { DateText, Price } from '../../components/Numbers'
import { Plural } from '../../components/Template'
import { Chip, ChipRow } from '../../components/ui/Chip'
import { getPurchaseRights, getPurchases, type PurchaseRights, type PurchaseStatus, type PurchaseSummary } from '../../data'
import { useI18n } from '../../i18n/context'
import { nouakchottToday } from '../../lib/days'
import { proErrorMessage } from '../../pro/errors'
import { useMembership } from '../../pro/membership'
import { ProPage } from '../../pro/ProPage'
import { InvoiceStatus } from '../../pro/purchases/InvoiceView'

const PAGE = 30
const linkButton = 'inline-flex h-11 items-center gap-2 rounded-control px-4 font-bold'

/** /pro/purchases — the supplier invoices, drafts first as the server orders them. */
export default function PurchasesPage() {
  const { t } = useI18n()
  const { membership, loading } = useMembership()
  if (loading) return null
  if (!membership || membership.status !== 'active') return <Navigate to="/pro" replace />
  return (
    <ProPage title={t.purchases.title} subtitle={<bdi>{membership.pharmacy.name}</bdi>} icon={ShoppingCart} back="/pro">
      <List key={membership.pharmacy_id} pharmacyId={membership.pharmacy_id} />
    </ProPage>
  )
}

function List({ pharmacyId }: { pharmacyId: string }) {
  const { t } = useI18n()
  const tp = t.purchases
  const [params, setParams] = useSearchParams()
  const supplier = params.get('supplier')
  const status = (['draft', 'approved', 'cancelled'] as const).find((s) => s === params.get('status')) ?? null
  const [rights, setRights] = useState<PurchaseRights | null>(null)
  const [data, setData] = useState<{ key: string; total: number; invoices: PurchaseSummary[] } | null>(null)
  const [error, setError] = useState<string | null>(null)
  const [more, setMore] = useState(false)
  const key = `${supplier ?? ''}|${status ?? ''}`

  useEffect(() => {
    let active = true
    getPurchaseRights(pharmacyId)
      .then((r) => active && setRights(r))
      .catch(() => undefined)
    return () => {
      active = false
    }
  }, [pharmacyId])

  useEffect(() => {
    let active = true
    setError(null)
    getPurchases(pharmacyId, { supplierId: supplier, status, limit: PAGE })
      .then((d) => active && setData({ key, total: d.total_count, invoices: d.invoices }))
      .catch((e) => active && setError(proErrorMessage(e, t)))
    return () => {
      active = false
    }
  }, [pharmacyId, supplier, status, key, t])

  const loadMore = async () => {
    if (!data) return
    setMore(true)
    try {
      const next = await getPurchases(pharmacyId, { supplierId: supplier, status, limit: PAGE, offset: data.invoices.length })
      setData({ key, total: next.total_count, invoices: [...data.invoices, ...next.invoices] })
    } catch (e) {
      setError(proErrorMessage(e, t))
    }
    setMore(false)
  }

  const choose = (next: PurchaseStatus | null) =>
    setParams(
      (old) => {
        const out = new URLSearchParams(old)
        if (next) out.set('status', next)
        else out.delete('status')
        return out
      },
      { replace: true },
    )
  const today = nouakchottToday()
  const shown = data?.key === key ? data : null
  const supplierName = supplier ? shown?.invoices[0]?.supplier : null

  return (
    <>
      <div className="flex flex-wrap gap-2">
        {rights?.can_write && (
          <Link to={`/pro/purchases/new${supplier ? `?supplier=${supplier}` : ''}`} className={`${linkButton} bg-navy text-white`}>
            <Plus size={20} aria-hidden="true" />
            {tp.newInvoice}
          </Link>
        )}
        <Link to="/pro/suppliers" className={`${linkButton} border border-edge bg-white`}>
          <Truck size={20} aria-hidden="true" />
          {tp.suppliers}
        </Link>
      </div>
      <ChipRow label={tp.statusLabel}>
        {([null, 'draft', 'approved', 'cancelled'] as const).map((s) => (
          <Chip key={s ?? 'all'} selected={status === s} onClick={() => choose(s)}>
            {s ? tp.status[s] : tp.all}
          </Chip>
        ))}
      </ChipRow>
      {supplier && (
        <p className="text-sm">
          {supplierName && (
            <span className="font-bold">
              <bdi>{supplierName}</bdi>
              {' · '}
            </span>
          )}
          <Link to="/pro/purchases" className="font-semibold text-teal-dark underline">
            {tp.allSuppliers}
          </Link>
        </p>
      )}
      {error && <Alert kind="error">{error}</Alert>}
      {!shown ? (
        !error && (
          <p role="status" className="inline-flex items-center gap-2 text-slate">
            <LoaderCircle size={18} aria-hidden="true" className="motion-safe:animate-spin" />
            {t.common.loading}
          </p>
        )
      ) : shown.invoices.length === 0 ? (
        <p className="rounded-card border border-dashed border-edge bg-white p-4 text-slate">{tp.noInvoices}</p>
      ) : (
        <ul className="grid gap-2 lg:grid-cols-2">
          {shown.invoices.map((i) => (
            <li key={i.id}>
              <Link to={`/pro/purchases/${i.id}`} className="flex h-full items-start justify-between gap-3 rounded-card border border-edge bg-white p-3 hover:border-teal">
                <span className="flex min-w-0 flex-col items-start gap-0.5">
                  <bdi className="font-bold break-words">{i.supplier}</bdi>
                  <span className="text-sm text-slate">
                    <bdi dir="ltr">{i.ref}</bdi> · <DateText day={i.date} />
                  </span>
                  <span className="text-sm text-slate">
                    <Plural n={i.lines} forms={tp.lines} />
                  </span>
                  <InvoiceStatus status={i.status} />
                  {i.in_opening && <span className="text-xs font-semibold text-warn-ink">{t.parties.forRecord}</span>}
                </span>
                {i.total !== null && (
                  <span className="flex shrink-0 flex-col items-end gap-0.5">
                    <span className={`font-extrabold ${i.status === 'cancelled' ? 'text-slate line-through' : ''}`}>
                      <Price value={i.total} />
                    </span>
                    {!!i.outstanding && (
                      <span className={`text-sm font-semibold ${i.due_date && i.due_date < today ? 'text-danger' : 'text-warn-ink'}`}>
                        {i.due_date && i.due_date < today ? tp.overdue : tp.owed}: <Price value={i.outstanding} />
                      </span>
                    )}
                  </span>
                )}
              </Link>
            </li>
          ))}
        </ul>
      )}
      {shown && shown.invoices.length < shown.total && (
        <Button type="button" variant="secondary" loading={more} onClick={() => void loadMore()} className="self-center">
          {tp.more}
        </Button>
      )}
    </>
  )
}
