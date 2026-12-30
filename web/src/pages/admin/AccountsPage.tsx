import { LoaderCircle, Users } from 'lucide-react'
import { useEffect, useState } from 'react'
import { Link } from 'react-router'
import { Alert, TextField } from '../../components/Form'
import { DayText, Phone } from '../../components/Numbers'
import { Chip, ChipRow } from '../../components/ui/Chip'
import { getAccountMemberships, getAdminAccounts, type AccountMembership, type AdminAccountFilter, type AdminAccountRow } from '../../data'
import { useI18n } from '../../i18n/context'
import { proErrorMessage } from '../../pro/errors'
import { useRoleLabel } from '../../pro/PharmacySwitcher'
import { ProPage } from '../../pro/ProPage'

/** Supervisor: every account with its kind (pharmacist or viewer), a filter and a search (044). */
export default function AccountsPage() {
  const { t } = useI18n()
  const ta = t.viewer.admin
  const [filter, setFilter] = useState<AdminAccountFilter>('all')
  const [search, setSearch] = useState('')
  const [data, setData] = useState<{ total: number; rows: AdminAccountRow[] } | null>(null)
  const [error, setError] = useState<string | null>(null)
  const [memberships, setMemberships] = useState<Record<string, AccountMembership[]>>({})
  const roleLabel = useRoleLabel()

  useEffect(() => {
    const ids = data?.rows.map((r) => r.user_id) ?? []
    if (ids.length === 0) return
    let active = true
    getAccountMemberships(ids)
      .then((m) => active && setMemberships(m))
      .catch(() => {}) // the list works without them; logged by the data layer
    return () => {
      active = false
    }
  }, [data])

  useEffect(() => {
    let active = true
    const timer = window.setTimeout(() => {
      getAdminAccounts(search, filter)
        .then((d) => {
          if (!active) return
          setData(d)
          setError(null)
        })
        .catch((e) => active && setError(proErrorMessage(e, t)))
    }, 250)
    return () => {
      active = false
      window.clearTimeout(timer)
    }
  }, [search, filter, t])

  const labels: Record<AdminAccountFilter, string> = { all: ta.filterAll, pharmacist: ta.filterPharmacists, viewer: ta.filterViewers }
  return (
    <ProPage title={ta.title} icon={Users} back="/admin">
      <ChipRow label={ta.kind}>
        {(['all', 'pharmacist', 'viewer'] as const).map((f) => (
          <Chip key={f} selected={filter === f} onClick={() => setFilter(f)}>
            {labels[f]}
          </Chip>
        ))}
      </ChipRow>
      <TextField label={ta.search} value={search} onChange={(e) => setSearch(e.target.value)} />
      {error && <Alert kind="error">{error}</Alert>}
      {!data ? (
        !error && (
          <p role="status" className="inline-flex items-center gap-2 text-slate">
            <LoaderCircle size={18} aria-hidden="true" className="motion-safe:animate-spin" />
            {t.common.loading}
          </p>
        )
      ) : data.rows.length === 0 ? (
        <p className="rounded-card bg-white p-4 text-slate">{ta.none}</p>
      ) : (
        <ul className="grid gap-3 lg:grid-cols-2">
          {data.rows.map((r) => (
            <li key={r.user_id}>
              <Link to={`/admin/accounts/${r.user_id}`} className="flex flex-col gap-1 rounded-card bg-white p-4 focus-visible:outline-2 focus-visible:outline-teal">
                <span className="flex flex-wrap items-center gap-2">
                  <bdi className="font-bold">{r.name ?? r.email}</bdi>
                  <span className="rounded-full bg-mist px-2.5 py-0.5 text-xs font-semibold">{r.account_kind === 'viewer' ? ta.kindViewer : ta.kindPharmacist}</span>
                </span>
                <span className="text-sm text-slate">
                  {r.email}
                  {r.phone && (
                    <>
                      {' · '}
                      <Phone value={r.phone} />
                    </>
                  )}
                  {' · '}
                  {t.adminPh.registered} <DayText day={r.created_at.slice(0, 10)} />
                </span>
                {memberships[r.user_id]?.map((m) => (
                  <span key={`${m.pharmacy_id}${m.role}`} className="text-sm">
                    <bdi>{m.name}</bdi> ({m.role === 'viewer' ? ta.kindViewer : roleLabel(m.role)}
                    {m.status === 'pending' && ` · ${t.adminPanel.pending}`})
                  </span>
                ))}
              </Link>
            </li>
          ))}
        </ul>
      )}
    </ProPage>
  )
}
