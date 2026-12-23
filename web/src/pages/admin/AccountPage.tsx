import { LoaderCircle, UserRound } from 'lucide-react'
import { useEffect, useState } from 'react'
import { Link, useParams } from 'react-router'
import { Alert } from '../../components/Form'
import { DayText, Phone } from '../../components/Numbers'
import { getAdminAccount, type AdminAccount } from '../../data'
import { useI18n } from '../../i18n/context'
import { proErrorMessage } from '../../pro/errors'
import { useRoleLabel } from '../../pro/PharmacySwitcher'
import { ProPage } from '../../pro/ProPage'

/** Supervisor: one account, its pharmacies and its role in each (039). */
export default function AccountPage() {
  const { t } = useI18n()
  const ta = t.adminPh
  const { id } = useParams()
  const roleLabel = useRoleLabel()
  const [data, setData] = useState<AdminAccount | null>(null)
  const [error, setError] = useState<string | null>(null)

  useEffect(() => {
    let active = true
    if (!id) return
    getAdminAccount(id)
      .then((d) => active && setData(d))
      .catch((e) => active && setError(proErrorMessage(e, t)))
    return () => {
      active = false
    }
  }, [id, t])

  return (
    <ProPage title={data?.name ?? ta.account} icon={UserRound} back="/admin/pharmacies">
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
            <p className="text-sm">
              {data.email}
              {data.phone && (
                <>
                  {' · '}
                  <Phone value={data.phone} />
                </>
              )}
              {' · '}
              {ta.registered} <DayText day={data.created_at.slice(0, 10)} />
            </p>
            <h2 className="text-lg">{ta.accountPharmacies}</h2>
            {data.pharmacies.length === 0 ? (
              <p className="rounded-card bg-white p-4 text-slate">{ta.none0}</p>
            ) : (
              <ul className="grid gap-3 lg:grid-cols-2">
                {data.pharmacies.map((p) => (
                  <li key={p.pharmacy_id} className="rounded-card bg-white p-4">
                    <p className="font-bold">{p.name}</p>
                    <p className="text-sm text-slate">
                      {p.quartier} · {roleLabel(p.role)} · {ta[p.state]}
                      {p.is_test && ` · ${ta.isTest}`}
                      {p.ends_at && (
                        <>
                          {' · '}
                          {ta.endsAt} <DayText day={p.ends_at.slice(0, 10)} />
                        </>
                      )}
                    </p>
                  </li>
                ))}
              </ul>
            )}
            <Link to="/admin/pharmacies" className="text-sm underline">
              {ta.title}
            </Link>
          </>
        )}
    </ProPage>
  )
}
