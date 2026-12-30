import { LoaderCircle, Trash2, TriangleAlert, UserRound } from 'lucide-react'
import { useEffect, useState } from 'react'
import { Link, useNavigate, useParams } from 'react-router'
import { ConfirmWordSheet } from '../../components/ConfirmWordSheet'
import { Alert } from '../../components/Form'
import { DayText, Phone } from '../../components/Numbers'
import { adminLinkViewer, adminSetAccountKind, adminUnlinkViewer, deleteAccount, getAdminAccount, getAdminPharmacies, isIncomplete, type AdminAccount, type AdminPharmacyRow } from '../../data'
import { Button } from '../../components/ui/Button'
import { TextField } from '../../components/Form'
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

  const [version, setVersion] = useState(0)
  useEffect(() => {
    let active = true
    if (!id) return
    getAdminAccount(id)
      .then((d) => active && setData(d))
      .catch((e) => active && setError(proErrorMessage(e, t)))
    return () => {
      active = false
    }
  }, [id, t, version])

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
                    <p className="font-bold">
                      <Link className="underline" to={`/admin/pharmacies/${p.pharmacy_id}`}>
                        {p.name}
                      </Link>
                    </p>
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
            <KindSection account={data} onChanged={() => setVersion((v) => v + 1)} />
            <DeleteSection account={data} />
            <Link to="/admin/pharmacies" className="text-sm underline">
              {ta.title}
            </Link>
          </>
        )}
    </ProPage>
  )
}

/** Permanent deletion of the account. A pharmacy's primary owner is deleted only after the pharmacy (089). */
function DeleteSection({ account }: { account: AdminAccount }) {
  const { t } = useI18n()
  const tp = t.adminPanel
  const navigate = useNavigate()
  const [open, setOpen] = useState(false)
  const owned = account.pharmacies.filter((p) => p.role === 'owner')
  const word = account.email || account.phone || account.user_id

  return (
    <section className="flex flex-col gap-3 rounded-card border-2 border-danger bg-white p-4">
      <h2 className="inline-flex items-center gap-2 text-lg text-danger">
        <TriangleAlert size={20} aria-hidden="true" />
        {tp.dangerTitle}
      </h2>
      {owned.length > 0 ? (
        <>
          <p className="text-sm font-semibold text-warn-ink">{tp.ownerWarning}</p>
          <ul className="text-sm">
            {owned.map((p) => (
              <li key={p.pharmacy_id}>
                <Link className="font-semibold underline" to={`/admin/pharmacies/${p.pharmacy_id}`}>
                  <bdi>{p.name}</bdi>
                </Link>
              </li>
            ))}
          </ul>
        </>
      ) : (
        <p className="text-sm">{tp.deleteAccountLead}</p>
      )}
      <Button variant="danger" className="self-start" disabled={owned.length > 0} onClick={() => setOpen(true)}>
        <Trash2 size={16} aria-hidden="true" />
        {tp.deleteAccount}
      </Button>
      <ConfirmWordSheet
        open={open}
        onClose={() => setOpen(false)}
        title={tp.deleteAccount}
        word={word}
        action={tp.deleteForever}
        onConfirm={async () => {
          try {
            await deleteAccount(account.user_id, word)
            navigate('/admin/accounts', { replace: true })
            return null
          } catch (e) {
            return proErrorMessage(e, t)
          }
        }}
      >
        <p className="text-sm font-bold text-warn-ink">{tp.noUndo}</p>
        <p className="text-sm">{tp.deleteAccountLead}</p>
        <p className="text-sm">
          <bdi>{word}</bdi>
        </p>
      </ConfirmWordSheet>
    </section>
  )
}

/** Account kind, the viewer's links (link / unlink with a reason) and the link log (044). */
function KindSection({ account, onChanged }: { account: AdminAccount; onChanged: () => void }) {
  const { t } = useI18n()
  const tv = t.viewer.admin
  const viewer = account.account_kind === 'viewer'
  const [reason, setReason] = useState('')
  const [search, setSearch] = useState('')
  const [found, setFound] = useState<AdminPharmacyRow[]>([])
  const [busy, setBusy] = useState(false)
  const [message, setMessage] = useState<{ kind: 'success' | 'error'; text: string } | null>(null)

  useEffect(() => {
    if (!viewer || search.trim().length < 2) {
      setFound([])
      return
    }
    let active = true
    const timer = window.setTimeout(() => {
      getAdminPharmacies(search, 'all', 8)
        .then((d) => active && setFound(d.rows.filter((r): r is AdminPharmacyRow => !isIncomplete(r))))
        .catch(() => active && setFound([]))
    }, 250)
    return () => {
      active = false
      window.clearTimeout(timer)
    }
  }, [search, viewer])

  const run = async (action: () => Promise<void>) => {
    setBusy(true)
    setMessage(null)
    try {
      await action()
      setMessage({ kind: 'success', text: tv.done })
      onChanged()
    } catch (e) {
      setMessage({ kind: 'error', text: proErrorMessage(e, t) })
    } finally {
      setBusy(false)
    }
  }
  const why = reason.trim() || null
  const other = viewer ? 'pharmacist' : 'viewer'

  return (
    <section className="flex flex-col gap-3 rounded-card bg-white p-4">
      <h2 className="text-lg">{tv.kind}</h2>
      <p className="font-semibold">{viewer ? tv.kindViewer : tv.kindPharmacist}</p>
      <TextField label={tv.reason} value={reason} onChange={(e) => setReason(e.target.value)} />
      {message && <Alert kind={message.kind}>{message.text}</Alert>}

      {viewer && (
        <>
          <h3 className="text-base font-bold">{tv.links}</h3>
          {account.viewer_links.length === 0 ? (
            <p className="text-sm text-slate">{tv.noLinks}</p>
          ) : (
            <ul className="flex flex-col divide-y divide-edge">
              {account.viewer_links.map((l) => (
                <li key={l.link_id} className="flex flex-wrap items-center gap-3 py-2">
                  <span className="min-w-0 flex-1">
                    <bdi className="font-semibold">{l.name}</bdi>
                    <span className="text-sm text-slate"> · {l.status}</span>
                  </span>
                  <Button variant="danger" disabled={busy} onClick={() => void run(() => adminUnlinkViewer(l.pharmacy_id, account.user_id, why))}>
                    {tv.unlink}
                  </Button>
                </li>
              ))}
            </ul>
          )}
          <h3 className="text-base font-bold">{tv.linkTitle}</h3>
          <TextField label={tv.linkPharmacy} value={search} onChange={(e) => setSearch(e.target.value)} />
          {found.length > 0 && (
            <ul className="flex flex-col divide-y divide-edge">
              {found.map((p) => (
                <li key={p.pharmacy_id} className="flex flex-wrap items-center gap-3 py-2">
                  <span className="min-w-0 flex-1">
                    <bdi className="font-semibold">{p.name}</bdi>
                    {p.quartier && <span className="text-sm text-slate"> · {p.quartier}</span>}
                  </span>
                  <Button disabled={busy} onClick={() => void run(() => adminLinkViewer(p.pharmacy_id, account.user_id, why))}>
                    {tv.link}
                  </Button>
                </li>
              ))}
            </ul>
          )}
          {account.link_log.length > 0 && (
            <>
              <h3 className="text-base font-bold">{tv.log}</h3>
              <ul className="flex flex-col gap-1 text-sm text-slate">
                {account.link_log.map((l) => (
                  <li key={l.id}>
                    <DayText day={l.at.slice(0, 10)} /> · {l.action} · {l.actor_kind}
                    {l.pharmacy_name && <> · <bdi>{l.pharmacy_name}</bdi></>}
                  </li>
                ))}
              </ul>
            </>
          )}
        </>
      )}

      <Button variant="soft" disabled={busy || !reason.trim()} className="self-start" onClick={() => void run(() => adminSetAccountKind(account.user_id, other, reason.trim()))}>
        {tv.changeTo.replace('{kind}', other === 'viewer' ? tv.kindViewer : tv.kindPharmacist)}
      </Button>
    </section>
  )
}
