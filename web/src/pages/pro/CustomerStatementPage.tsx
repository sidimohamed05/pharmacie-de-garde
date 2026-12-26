import { Banknote, LoaderCircle, ScrollText } from 'lucide-react'
import { useCallback, useEffect, useState } from 'react'
import { Navigate, useParams } from 'react-router'
import { Alert, Button } from '../../components/Form'
import { Money, Phone } from '../../components/Numbers'
import { BottomSheet } from '../../components/ui/BottomSheet'
import { getCustomerStatement, isManagerRole, setCustomerOpening, type CustomerStatement } from '../../data'
import { useI18n } from '../../i18n/context'
import { proErrorMessage } from '../../pro/errors'
import { useMembership } from '../../pro/membership'
import { CustomerPaymentForm } from '../../pro/parties/CustomerPaymentForm'
import { StatementView, type Account } from '../../pro/parties/StatementView'
import { ProPage } from '../../pro/ProPage'
import { useMethods } from '../../pro/sales/methods'

/** /pro/customers/:id — the account of a customer. */
export default function CustomerStatementPage() {
  const { t } = useI18n()
  const { membership, loading } = useMembership()
  const { id = '' } = useParams()
  if (loading) return null
  if (!membership || membership.status !== 'active') return <Navigate to="/pro" replace />
  return (
    <ProPage title={t.parties.statement} subtitle={<bdi>{membership.pharmacy.name}</bdi>} icon={ScrollText} back="/pro/customers">
      <Statement
        key={id}
        pharmacyId={membership.pharmacy_id}
        pharmacyName={membership.pharmacy.name}
        customerId={id}
        manager={isManagerRole(membership.role)}
        readOnly={membership.role === 'viewer'}
      />
    </ProPage>
  )
}

function Statement({
  pharmacyId,
  pharmacyName,
  customerId,
  manager,
  readOnly,
}: {
  pharmacyId: string
  pharmacyName: string
  customerId: string
  manager: boolean
  readOnly: boolean
}) {
  const { t } = useI18n()
  const tp = t.parties
  const { name: methodName } = useMethods(pharmacyId)
  const [data, setData] = useState<CustomerStatement | null>(null)
  const [error, setError] = useState<string | null>(null)
  const [paying, setPaying] = useState(false)

  const load = useCallback(async () => {
    try {
      setData(await getCustomerStatement(pharmacyId, customerId))
    } catch (e) {
      setError(proErrorMessage(e, t))
    }
  }, [pharmacyId, customerId, t])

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

  const c = data.customer
  const account: Account = {
    name: c.name,
    openingBalance: data.opening_balance,
    openingDate: data.opening_date,
    hasOpening: data.has_opening,
    gtiLines: data.gti_lines ?? 0,
    totalDebit: data.total_debit,
    totalCredit: data.total_credit,
    balance: data.balance,
    rows: data.rows.map((r) => ({
      label:
        r.kind === 'payment'
          ? `${tp.journal.kinds.collection} · ${methodName(r.method ?? 'cash')}`
          : r.kind === 'return'
            ? t.returns.customerReturn
          : r.kind === 'gti'
            ? t.purchases.moves.gti
            : t.purchases.moves.sale,
      day: r.day,
      ref: r.ref ?? null,
      invoiceId: null,
      reference: r.reference,
      details: r.details,
      debit: r.debit,
      credit: r.credit,
      balance: r.balance,
      counted: r.counted,
    })),
  }

  return (
    <>
      <StatementView
        account={account}
        pharmacyName={pharmacyName}
        columns={{ debit: tp.colDebit, credit: tp.colCredit }}
        openingHint={tp.openingCustomerHint}
        onSetOpening={
          manager
            ? async (amount, date) => {
                await setCustomerOpening(pharmacyId, c.id, amount, date)
                await load()
              }
            : null
        }
        actions={
          !readOnly &&
          data.balance > 0 && (
            <Button type="button" onClick={() => setPaying(true)}>
              <Banknote size={18} aria-hidden="true" />
              {tp.pay}
            </Button>
          )
        }
        header={
          <>
            <h2 className="text-lg font-bold break-words">
              <bdi>{c.name}</bdi>
            </h2>
            <p className="text-sm text-slate">{tp.kinds[c.kind]}</p>
            {c.phone && (
              <p className="text-sm">
                <Phone value={c.phone} />
              </p>
            )}
            {c.credit_limit !== null && (
              <p className="text-sm">
                {tp.limitLabel}: <Money value={c.credit_limit} />
              </p>
            )}
            {c.note && <p className="text-sm break-words text-slate">{c.note}</p>}
          </>
        }
      />
      <BottomSheet open={paying} onClose={() => setPaying(false)} title={tp.payTitle}>
        {paying && (
          <CustomerPaymentForm
            pharmacyId={pharmacyId}
            customerId={c.id}
            due={data.balance}
            onPaid={() => {
              setPaying(false)
              void load()
            }}
          />
        )}
      </BottomSheet>
    </>
  )
}
