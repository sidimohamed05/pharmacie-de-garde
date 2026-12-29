import { Camera, LoaderCircle, ScrollText } from 'lucide-react'
import { useCallback, useEffect, useState } from 'react'
import { Navigate, useParams } from 'react-router'
import { Alert } from '../../components/Form'
import { Money, Phone } from '../../components/Numbers'
import { BottomSheet } from '../../components/ui/BottomSheet'
import { getSupplierStatement, isManagerRole, setSupplierOpening, type SupplierStatement } from '../../data'
import { useI18n } from '../../i18n/context'
import { proErrorMessage } from '../../pro/errors'
import { useMembership } from '../../pro/membership'
import { StatementView, type Account } from '../../pro/parties/StatementView'
import { ProPage } from '../../pro/ProPage'
import { InvoicePhotos } from '../../pro/purchases/InvoicePhotos'
import { statementLabel } from '../../pro/purchases/statementLabel'
import { useMethods } from '../../pro/sales/methods'

/** /pro/suppliers/:id — the account of a supplier: opening balance, movements, running balance. */
export default function StatementPage() {
  const { t } = useI18n()
  const { membership, loading } = useMembership()
  const { id = '' } = useParams()
  if (loading) return null
  if (!membership || membership.status !== 'active') return <Navigate to="/pro" replace />
  return (
    <ProPage title={t.purchases.statement} subtitle={<bdi>{membership.pharmacy.name}</bdi>} icon={ScrollText} back="/pro/suppliers">
      <Statement
        key={id}
        pharmacyId={membership.pharmacy_id}
        pharmacyName={membership.pharmacy.name}
        supplierId={id}
        canSetOpening={isManagerRole(membership.role)}
      />
    </ProPage>
  )
}

function Statement({
  pharmacyId,
  pharmacyName,
  supplierId,
  canSetOpening,
}: {
  pharmacyId: string
  pharmacyName: string
  supplierId: string
  canSetOpening: boolean
}) {
  const { t } = useI18n()
  const tp = t.purchases
  const { name: methodName } = useMethods(pharmacyId)
  const [data, setData] = useState<SupplierStatement | null>(null)
  const [error, setError] = useState<string | null>(null)
  // The payment whose receipt is open.
  const [receipt, setReceipt] = useState<string | null>(null)

  const load = useCallback(async () => {
    try {
      setData(await getSupplierStatement(pharmacyId, supplierId))
    } catch (e) {
      setError(proErrorMessage(e, t))
    }
  }, [pharmacyId, supplierId, t])

  useEffect(() => {
    void load()
  }, [load])

  if (error) return <Alert kind="error">{error}</Alert>
  if (!data) {
    return (
      <p role="status" className="inline-flex items-center gap-2 text-slate">
        <LoaderCircle size={18} aria-hidden="true" className="motion-safe:animate-spin" />
        {t.common.loading}
      </p>
    )
  }

  const s = data.supplier
  const phones = [s.phone, ...s.other_phones].filter((p): p is string => !!p)
  const account: Account = {
    name: s.name,
    openingBalance: data.opening_balance,
    openingDate: data.opening_date,
    hasOpening: data.has_opening ?? data.opening_date !== null,
    gtiLines: data.gti_lines ?? 0,
    totalDebit: data.total_debit,
    totalCredit: data.total_credit,
    balance: data.balance,
    rows: data.rows.map((r) => ({
      label: statementLabel(r, tp, t.noCash, methodName),
      day: r.day,
      ref: r.ref,
      invoiceId: r.invoice_id,
      reference: r.reference,
      details: r.settle_note ?? null,
      debit: r.debit,
      credit: r.credit,
      balance: r.balance,
      counted: r.counted ?? true,
      extra: (
        <>
          {!!r.refunded && (
            <span className="block text-slate">
              {tp.returnValue}: <Money value={r.returned ?? 0} /> · {tp.refunded}: <Money value={r.refunded} />
            </span>
          )}
          {r.payment_key && (
            <button
              type="button"
              onClick={() => setReceipt(r.payment_key!)}
              className="inline-flex min-h-9 items-center gap-1 font-semibold text-teal-dark underline print:hidden"
            >
              <Camera size={14} aria-hidden="true" />
              {tp.receipt}
            </button>
          )}
        </>
      ),
    })),
  }

  return (
    <>
    <StatementView
      account={account}
      pharmacyName={pharmacyName}
      columns={{ debit: tp.colDebit, credit: tp.colCredit }}
      openingHint={t.parties.openingSupplierHint}
      onSetOpening={
        canSetOpening
          ? async (amount, date) => {
              await setSupplierOpening(pharmacyId, s.id, amount, date)
              await load()
            }
          : null
      }
      header={
        <>
          <h2 className="text-lg font-bold break-words">
            <bdi>{s.name}</bdi>
          </h2>
          {s.customer_no && (
            <p className="text-sm">
              {tp.customerNo}: <bdi dir="ltr">{s.customer_no}</bdi>
            </p>
          )}
          {s.rep_name && (
            <p className="text-sm">
              {tp.repName}: <bdi>{s.rep_name}</bdi>
            </p>
          )}
          {phones.length > 0 && (
            <p className="flex flex-wrap gap-3 text-sm">
              {phones.map((p) => (
                <Phone key={p} value={p} />
              ))}
            </p>
          )}
        </>
      }
    />
    <BottomSheet open={receipt !== null} onClose={() => setReceipt(null)} title={tp.receipt}>
      {receipt && (
        <InvoicePhotos pharmacyId={pharmacyId} invoiceId={receipt} exists canAdd={canSetOpening} canRemove={canSetOpening} title={tp.receiptPhoto} />
      )}
    </BottomSheet>
    </>
  )
}
