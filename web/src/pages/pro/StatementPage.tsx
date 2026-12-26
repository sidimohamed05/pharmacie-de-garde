import { FileSpreadsheet, LoaderCircle, Printer, ScrollText, TriangleAlert } from 'lucide-react'
import { useEffect, useState } from 'react'
import { Link, Navigate, useParams } from 'react-router'
import { Alert, Button } from '../../components/Form'
import { DateText, Money, Phone } from '../../components/Numbers'
import { getSupplierStatement, type SupplierStatement } from '../../data'
import { useI18n } from '../../i18n/context'
import { isNativeApp } from '../../lib/native'
import { proErrorMessage } from '../../pro/errors'
import { useMembership } from '../../pro/membership'
import { ProPage } from '../../pro/ProPage'
import { downloadStatement } from '../../pro/purchases/statementExport'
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
      <Statement key={id} pharmacyId={membership.pharmacy_id} pharmacyName={membership.pharmacy.name} supplierId={id} />
    </ProPage>
  )
}

function Statement({ pharmacyId, pharmacyName, supplierId }: { pharmacyId: string; pharmacyName: string; supplierId: string }) {
  const { t, dir } = useI18n()
  const tp = t.purchases
  const { name: methodName } = useMethods(pharmacyId)
  const [data, setData] = useState<SupplierStatement | null>(null)
  const [error, setError] = useState<string | null>(null)
  const [exportError, setExportError] = useState<string | null>(null)

  useEffect(() => {
    let live = true
    getSupplierStatement(pharmacyId, supplierId)
      .then((s) => live && setData(s))
      .catch((e) => live && setError(proErrorMessage(e, t)))
    return () => {
      live = false
    }
  }, [pharmacyId, supplierId, t])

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
  const cell = 'px-3 py-2 text-end align-top whitespace-nowrap'
  // On a phone the two amount columns would push the balance off the screen: the amount goes under the movement.
  const side = `${cell} hidden sm:table-cell print:table-cell`
  const amount = (value: number) => (value ? <Money value={value} /> : '—')

  return (
    <div className="mb-4 flex flex-col gap-4">
      <section className="flex flex-col gap-1 rounded-card border border-edge bg-white p-4">
        {/* The paper says whose account it is. */}
        <p className="hidden text-sm text-slate print:block">
          <bdi>{pharmacyName}</bdi>
        </p>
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
      </section>

      <p className="flex flex-wrap justify-between gap-2 rounded-card bg-navy p-4 font-display text-xl font-extrabold text-white print:border print:border-navy print:bg-white print:text-navy">
        <span>{tp.balanceDue}</span>
        <span className="text-lime print:text-navy">
          <Money value={data.balance} />
        </span>
      </p>

      <div className="flex flex-wrap gap-2 print:hidden">
        <Button
          type="button"
          variant="secondary"
          onClick={() =>
            void downloadStatement(data, { t, rtl: dir === 'rtl', methodName, fileName: `dawai-${s.name.replace(/[^\p{L}\p{N}]+/gu, '-')}.xlsx` }).catch(
              (e) => setExportError(proErrorMessage(e, t)),
            )
          }
        >
          <FileSpreadsheet size={18} aria-hidden="true" />
          {tp.exportExcel}
        </Button>
        {/* The Android app has no print window. */}
        {!isNativeApp && (
          <Button type="button" variant="secondary" onClick={() => window.print()}>
            <Printer size={18} aria-hidden="true" />
            {tp.print}
          </Button>
        )}
      </div>

      {exportError && <Alert kind="error">{exportError}</Alert>}

      <div className="overflow-x-auto rounded-card border border-edge bg-white print:overflow-visible print:border-0">
        <table className="w-full text-sm">
          <thead>
            <tr className="border-b border-edge bg-mist">
              <th className="px-3 py-2 text-start">{tp.colMove}</th>
              <th className={side}>{tp.colDebit}</th>
              <th className={side}>{tp.colCredit}</th>
              <th className={cell}>{tp.colBalance}</th>
            </tr>
          </thead>
          <tbody>
            <tr className="border-b border-edge">
              <td className="px-3 py-2">
                <span className="block font-bold">{tp.opening}</span>
                {data.opening_date && <DateText day={data.opening_date} />}
              </td>
              <td className={side}>—</td>
              <td className={side}>—</td>
              <td className={`${cell} font-bold`}>
                <Money value={data.opening_balance} />
              </td>
            </tr>
            {data.rows.map((r, i) => (
              <tr key={i} className="border-b border-edge break-inside-avoid">
                <td className="px-3 py-2">
                  <span className="block font-bold">{statementLabel(r, tp, methodName)}</span>
                  <DateText day={r.day} />
                  {r.ref && (
                    <>
                      {' · '}
                      {r.invoice_id ? (
                        <Link to={`/pro/purchases/${r.invoice_id}`} className="text-teal-dark underline">
                          <bdi dir="ltr">{r.ref}</bdi>
                        </Link>
                      ) : (
                        <bdi dir="ltr">{r.ref}</bdi>
                      )}
                    </>
                  )}
                  {r.reference && (
                    <>
                      {' · '}
                      <bdi dir="ltr">{r.reference}</bdi>
                    </>
                  )}
                  <span className="block font-semibold sm:hidden print:hidden">
                    {r.debit ? tp.colDebit : tp.colCredit}: <Money value={r.debit || r.credit} />
                  </span>
                  {!!r.refunded && (
                    <span className="block text-slate">
                      {tp.returnValue}: <Money value={r.returned ?? 0} /> · {tp.refunded}: <Money value={r.refunded} />
                    </span>
                  )}
                  {r.before_opening && (
                    <span className="mt-1 flex items-start gap-1 font-semibold text-warn-ink">
                      <TriangleAlert size={14} aria-hidden="true" className="mt-0.5 shrink-0" />
                      {tp.beforeOpening}
                    </span>
                  )}
                </td>
                <td className={side}>{amount(r.debit)}</td>
                <td className={side}>{amount(r.credit)}</td>
                <td className={`${cell} font-bold`}>
                  <Money value={r.balance} />
                </td>
              </tr>
            ))}
            <tr className="bg-mist font-bold">
              <td className="px-3 py-2">{tp.total}</td>
              <td className={side}>
                <Money value={data.total_debit} />
              </td>
              <td className={side}>
                <Money value={data.total_credit} />
              </td>
              <td className={cell}>
                <Money value={data.balance} />
              </td>
            </tr>
          </tbody>
        </table>
      </div>
    </div>
  )
}
