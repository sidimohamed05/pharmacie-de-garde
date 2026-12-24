import { LayoutDashboard, LoaderCircle, MessageCircle, Phone as PhoneIcon } from 'lucide-react'
import { useEffect, useState } from 'react'
import { Link } from 'react-router'
import { Alert } from '../../components/Form'
import { DayText, Num, Phone, Price } from '../../components/Numbers'
import { getAdminDashboard, getUnregisteredCounts, type AdminDashboard } from '../../data'
import { useI18n } from '../../i18n/context'
import { whatsappUrl } from '../../lib/links'
import { proErrorMessage } from '../../pro/errors'
import { PricingPanel } from '../../pro/bgte/PricingPanel'
import { ProPage } from '../../pro/ProPage'

function Tile({ label, value, to }: { label: string; value: number; to?: string }) {
  const body = (
    <>
      <span className="font-display text-3xl font-extrabold">
        <Num value={value} />
      </span>
      <span className="text-sm text-slate">{label}</span>
    </>
  )
  const cls = 'flex flex-col gap-1 rounded-card bg-white p-4'
  return to ? (
    <Link to={to} className={`${cls} hover:ring-2 hover:ring-teal`}>
      {body}
    </Link>
  ) : (
    <div className={cls}>{body}</div>
  )
}

/** Supervisor home: counts, new sign-ups, pharmacies ending within a month, pending payments (039). */
export default function DashboardPage() {
  const { t } = useI18n()
  const ta = t.adminPh
  const [data, setData] = useState<AdminDashboard | null>(null)
  const [error, setError] = useState<string | null>(null)
  const [toReview, setToReview] = useState<number | null>(null)

  useEffect(() => {
    let active = true
    getAdminDashboard()
      .then((d) => active && setData(d))
      .catch((e) => active && setError(proErrorMessage(e, t)))
    // Pharmacy products waiting for the supervisor's decision (046): a failure here never hides the dashboard.
    getUnregisteredCounts()
      .then((c) => active && setToReview(c.pending_groups))
      .catch(() => undefined)
    return () => {
      active = false
    }
  }, [t])

  return (
    <ProPage title={ta.dash} icon={LayoutDashboard} back={null}>
      {error && <Alert kind="error">{error}</Alert>}
      {!data
        ? !error && (
            <p role="status" className="inline-flex items-center gap-2 text-slate">
              <LoaderCircle size={18} aria-hidden="true" className="motion-safe:animate-spin" />
              {t.common.loading}
            </p>
          )
        : (
          <>
            <section className="grid grid-cols-2 gap-3 lg:grid-cols-4">
              <Tile label={ta.total} value={data.total} to="/admin/pharmacies" />
              {(['none', 'trial', 'active', 'grace', 'expired', 'suspended'] as const).map((s) => (
                <Tile key={s} label={ta[s]} value={data.counts[s]} to="/admin/pharmacies" />
              ))}
              <Tile label={t.viewer.admin.viewersCount} value={data.viewers} to="/admin/accounts" />
              <Tile label={ta.newMonth} value={data.new_this_month} />
              <Tile label={ta.incompleteCount} value={data.incomplete_signups} to="/admin/pharmacies" />
              <Tile label={ta.pendingPayments} value={data.pending_payments} to="/admin/payments" />
              {toReview !== null && <Tile label={t.unreg.dash} value={toReview} to="/admin/unregistered" />}
            </section>
            <PricingPanel pharmacyId={null} />
            <h2 className="text-lg">{ta.endingSoon}</h2>
            {data.expiring.length === 0 ? (
              <p className="rounded-card bg-white p-4 text-slate">{ta.none0}</p>
            ) : (
              <ul className="grid gap-3 lg:grid-cols-2">
                {data.expiring.map((e) => (
                  <li key={e.pharmacy_id} className="flex flex-col gap-2 rounded-card bg-white p-4">
                    <p className="font-bold">
                      {e.name} <span className="text-sm font-normal text-slate">· {ta[e.state]}</span>
                    </p>
                    <p className="text-sm text-slate">
                      {ta.endsAt} <DayText day={e.ends_at.slice(0, 10)} /> ({ta.daysLeft.replace('{n}', String(e.days_left))})
                    </p>
                    <p className="text-sm">
                      {e.owner_name}
                      {e.owner_phone && (
                        <>
                          {' · '}
                          <Phone value={e.owner_phone} />
                        </>
                      )}
                    </p>
                    <div className="flex gap-2">
                      {e.owner_phone && (
                        <a href={`tel:${e.owner_phone}`} className="inline-flex h-11 items-center gap-2 rounded-control border border-edge px-4 text-sm font-medium">
                          <PhoneIcon size={16} aria-hidden="true" />
                          {ta.call}
                        </a>
                      )}
                      {e.whatsapp && (
                        <a
                          href={whatsappUrl(e.whatsapp, '')}
                          target="_blank"
                          rel="noreferrer"
                          className="inline-flex h-11 items-center gap-2 rounded-control border border-edge px-4 text-sm font-medium"
                        >
                          <MessageCircle size={16} aria-hidden="true" />
                          {ta.whatsapp}
                        </a>
                      )}
                    </div>
                  </li>
                ))}
              </ul>
            )}
            <h2 className="text-lg">{ta.pendingPayments}</h2>
            {data.pending_list.length === 0 ? (
              <p className="rounded-card bg-white p-4 text-slate">{ta.none0}</p>
            ) : (
              <ul className="flex flex-col gap-2">
                {data.pending_list.map((r) => (
                  <li key={r.id} className="flex flex-wrap items-center justify-between gap-2 rounded-card bg-white p-4 text-sm">
                    <span className="font-bold">{r.pharmacy_name}</span>
                    <span>
                      <Price value={r.amount_mru} /> · <DayText day={r.created_at.slice(0, 10)} />
                    </span>
                  </li>
                ))}
              </ul>
            )}
          </>
        )}
    </ProPage>
  )
}
