import { Building2, CircleCheck, CircleX, LoaderCircle, Plus } from 'lucide-react'
import { useEffect, useState } from 'react'
import { Link, useNavigate } from 'react-router'
import { Alert } from '../../components/Form'
import { Money, Num } from '../../components/Numbers'
import { getPharmaciesSummary, type PharmacyOverview } from '../../data'
import { useI18n } from '../../i18n/context'
import { proErrorMessage } from '../../pro/errors'
import { useMembership } from '../../pro/membership'
import { useRoleLabel } from '../../pro/PharmacySwitcher'
import { ProPage } from '../../pro/ProPage'

/** « My pharmacies at a glance »: today's figures of every pharmacy of the account, side by side (037). */
export default function OverviewPage() {
  const { t } = useI18n()
  const tm = t.multi
  const navigate = useNavigate()
  const { setActive, membership } = useMembership()
  const roleLabel = useRoleLabel()
  const [rows, setRows] = useState<PharmacyOverview[] | null>(null)
  const [error, setError] = useState<string | null>(null)

  useEffect(() => {
    let active = true
    getPharmaciesSummary()
      .then((d) => active && setRows(d))
      .catch((e) => active && setError(proErrorMessage(e, t)))
    return () => {
      active = false
    }
  }, [t])

  const owner = membership?.role === 'owner'

  return (
    <ProPage title={tm.overview} subtitle={tm.overviewLead} icon={Building2}>
      {error && <Alert kind="error">{error}</Alert>}
      {!rows ? (
        !error && (
          <p role="status" className="inline-flex items-center gap-2 text-slate">
            <LoaderCircle size={18} aria-hidden="true" className="motion-safe:animate-spin" />
            {t.common.loading}
          </p>
        )
      ) : (
        <ul className="grid gap-3 lg:grid-cols-2">
          {rows.map((r) => (
            <li key={r.pharmacy_id} className="flex flex-col gap-3 rounded-card bg-white p-4">
              <div className="flex flex-wrap items-center gap-2">
                <h2 className="text-base font-bold">{r.name}</h2>
                <span className="text-xs text-slate">{roleLabel(r.role)}</span>
                <span className="inline-flex items-center gap-1 rounded-full bg-mist px-2.5 py-0.5 text-xs font-semibold">
                  {r.is_open ? <CircleCheck size={13} aria-hidden="true" /> : <CircleX size={13} aria-hidden="true" />}
                  {r.is_open ? tm.open : tm.closed}
                </span>
              </div>
              <dl className="grid grid-cols-2 gap-2 text-sm">
                <div>
                  <dt className="text-slate">{tm.sales}</dt>
                  <dd className="font-bold">
                    <Num value={r.sales_today} /> · <Num value={r.units_today} /> {tm.units}
                  </dd>
                </div>
                {r.revenue_today !== null && (
                  <div>
                    <dt className="text-slate">{tm.revenue}</dt>
                    <dd className="font-bold">
                      <Money value={r.revenue_today} />
                    </dd>
                  </div>
                )}
                <div>
                  <dt className="text-slate">{tm.present}</dt>
                  <dd className="font-bold">
                    <Num value={r.present_now} />
                  </dd>
                </div>
                <div>
                  <dt className="text-slate">{tm.waiting}</dt>
                  <dd className="font-bold">
                    <Num value={r.pending_reservations} />
                  </dd>
                </div>
              </dl>
              <button
                type="button"
                className="inline-flex h-11 items-center justify-center rounded-control bg-navy px-4 font-medium text-white"
                onClick={() => {
                  setActive(r.pharmacy_id)
                  navigate('/pro')
                }}
              >
                {tm.openIt}
              </button>
            </li>
          ))}
        </ul>
      )}
      <div className="flex flex-wrap gap-2">
        {owner && (
          <Link to="/pro/create?new=1" className="inline-flex h-11 items-center gap-2 rounded-control border border-edge bg-white px-4 font-medium">
            <Plus size={18} aria-hidden="true" />
            {tm.addPharmacy}
          </Link>
        )}
        <Link to="/pro/join?another=1" className="inline-flex h-11 items-center gap-2 rounded-control border border-edge bg-white px-4 font-medium">
          {t.pro.joinTitle}
        </Link>
      </div>
    </ProPage>
  )
}
