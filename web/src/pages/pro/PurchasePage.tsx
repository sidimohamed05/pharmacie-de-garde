import { CircleCheck, LoaderCircle, PackagePlus, ShoppingCart } from 'lucide-react'
import { useCallback, useEffect, useMemo, useRef, useState } from 'react'
import { Link, Navigate, useNavigate, useParams, useSearchParams } from 'react-router'
import { Alert } from '../../components/Form'
import {
  getPharmacyCatalog,
  getPurchase,
  getPurchaseRights,
  getStock,
  getSuppliers,
  type CatalogMedicine,
  type Purchase,
  type PurchaseRights,
  type StockItem,
  type Supplier,
} from '../../data'
import { useI18n } from '../../i18n/context'
import { proErrorMessage } from '../../pro/errors'
import { useMembership } from '../../pro/membership'
import { ProPage } from '../../pro/ProPage'
import { InvoiceEditor } from '../../pro/purchases/InvoiceEditor'
import { InvoiceView } from '../../pro/purchases/InvoiceView'
import { readStockInStart } from '../../pro/purchases/stockIn'

/** /pro/purchases/:id — « new », a draft being written, or an approved invoice. */
export default function PurchasePage() {
  const { t } = useI18n()
  const { membership, loading } = useMembership()
  const { id = 'new' } = useParams()
  if (loading) return null
  if (!membership || membership.status !== 'active') return <Navigate to="/pro" replace />
  return (
    <ProPage
      title={id === 'new' ? t.purchases.stockIn : t.purchases.invoice}
      subtitle={<bdi>{membership.pharmacy.name}</bdi>}
      icon={ShoppingCart}
      back="/pro/purchases"
    >
      <Invoice key={membership.pharmacy_id} pharmacyId={membership.pharmacy_id} id={id} />
    </ProPage>
  )
}

type Loaded = { rights: PurchaseRights; suppliers: Supplier[]; catalog: CatalogMedicine[]; stock: StockItem[] }

function Invoice({ pharmacyId, id }: { pharmacyId: string; id: string }) {
  const { t } = useI18n()
  const navigate = useNavigate()
  const [params] = useSearchParams()
  const [base, setBase] = useState<Loaded | null>(null)
  const [purchase, setPurchase] = useState<Purchase | null>(null)
  const [ready, setReady] = useState(false)
  // The address the screen holds. Saving a new invoice changes the address only: the editor already has it.
  const held = useRef<string | null>(null)
  const [error, setError] = useState<string | null>(null)
  const [approved, setApproved] = useState(false)
  // A new number = a fresh editor, filled from `purchase`.
  const [editorId, setEditorId] = useState(0)

  useEffect(() => {
    let active = true
    Promise.all([getPurchaseRights(pharmacyId), getSuppliers(pharmacyId), getPharmacyCatalog(pharmacyId).catch(() => []), getStock(pharmacyId).catch(() => [])])
      .then(([rights, suppliers, catalog, stock]) => active && setBase({ rights, suppliers, catalog, stock }))
      .catch((e) => active && setError(proErrorMessage(e, t)))
    return () => {
      active = false
    }
  }, [pharmacyId, t])

  const load = useCallback(
    async (invoiceId: string) => {
      try {
        const next = await getPurchase(pharmacyId, invoiceId)
        if (held.current !== invoiceId) return
        setPurchase(next)
        setReady(true)
      } catch (e) {
        setError(proErrorMessage(e, t))
      }
    },
    [pharmacyId, t],
  )

  useEffect(() => {
    if (held.current === id) return
    held.current = id
    setError(null)
    setApproved(false)
    setPurchase(null)
    setEditorId((n) => n + 1)
    setReady(id === 'new')
    if (id !== 'new') void load(id)
  }, [id, load])

  const prices = useMemo(() => new Map((base?.stock ?? []).flatMap((s) => (s.sale_price ? [[s.medicine_id, s.sale_price] as const] : []))), [base])
  const stockIds = useMemo(() => new Set((base?.stock ?? []).map((s) => s.medicine_id)), [base])

  if (error) return <Alert kind="error">{error}</Alert>
  if (!base || !ready) {
    return (
      <p role="status" className="inline-flex items-center gap-2 text-slate">
        <LoaderCircle size={18} aria-hidden="true" className="motion-safe:animate-spin" />
        {t.common.loading}
      </p>
    )
  }
  const editable = base.rights.can_write && (!purchase || purchase.status === 'draft')

  return (
    <div className="fields-clear contents">
      {approved && (
        <div className="flex flex-col gap-3 rounded-card border border-teal bg-teal-soft p-4 font-bold">
          <p role="status" className="flex items-center gap-2">
            <CircleCheck size={20} aria-hidden="true" />
            {t.purchases.approvedDone}
          </p>
          <div className="flex flex-wrap gap-2">
            <Link to="/pro/purchases/new" className="inline-flex h-11 items-center gap-2 rounded-control bg-navy px-4 text-white">
              <PackagePlus size={18} aria-hidden="true" />
              {t.purchases.enterAnother}
            </Link>
            <Link to="/pro/stock" className="inline-flex h-11 items-center rounded-control border border-edge bg-white px-4">
              {t.purchases.backToStock}
            </Link>
          </div>
        </div>
      )}
      {editable ? (
        <InvoiceEditor
          key={editorId}
          pharmacyId={pharmacyId}
          initial={purchase}
          startSupplierId={params.get('supplier') ?? ''}
          start={readStockInStart(params)}
          suppliers={base.suppliers}
          onSuppliersChanged={async () => {
            const suppliers = await getSuppliers(pharmacyId)
            setBase((b) => (b ? { ...b, suppliers } : b))
          }}
          rights={base.rights}
          catalog={base.catalog}
          stockIds={stockIds}
          prices={prices}
          onSaved={(invoiceId) => {
            held.current = invoiceId
            if (id !== invoiceId) navigate(`/pro/purchases/${invoiceId}`, { replace: true })
          }}
          onApproved={() => {
            setApproved(true)
            window.scrollTo(0, 0)
            if (held.current) void load(held.current)
          }}
        />
      ) : purchase ? (
        <div className="mx-auto flex w-full max-w-2xl flex-col gap-4">
          <InvoiceView pharmacyId={pharmacyId} purchase={purchase} rights={base.rights} onChanged={() => void load(purchase.id)} />
        </div>
      ) : (
        <Alert kind="info">{t.pro.errors.viewer_read_only}</Alert>
      )}
    </div>
  )
}
