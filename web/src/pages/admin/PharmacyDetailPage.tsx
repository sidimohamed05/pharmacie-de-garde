import { Ban, Download, LoaderCircle, Store, Trash2, TriangleAlert, Undo2 } from 'lucide-react'
import { useEffect, useState } from 'react'
import { Link, useNavigate, useParams } from 'react-router'
import { saveBackupExcel, saveBackupJson } from '../../admin/backupFile'
import { ConfirmWordSheet } from '../../components/ConfirmWordSheet'
import { Alert, Button, TextField } from '../../components/Form'
import { DayText, Num, Phone, Price, TimeOfDay } from '../../components/Numbers'
import { adminSuspend, adminUnsuspend, deletePharmacy, exportPharmacy, getPharmacyOverview, type PharmacyBackup, type AdminPharmacyOverview } from '../../data'
import { useI18n } from '../../i18n/context'
import { proErrorMessage } from '../../pro/errors'
import { useRoleLabel } from '../../pro/PharmacySwitcher'
import { ProPage } from '../../pro/ProPage'

/** Supervisor: one pharmacy, read only, then backup, deactivation and permanent deletion (089). */
export default function PharmacyDetailPage() {
  const { t } = useI18n()
  const tp = t.adminPanel
  const ta = t.adminPh
  const { id } = useParams()
  const navigate = useNavigate()
  const roleLabel = useRoleLabel()
  const [data, setData] = useState<AdminPharmacyOverview | null>(null)
  const [error, setError] = useState<string | null>(null)
  const [done, setDone] = useState<string | null>(null)
  const [busy, setBusy] = useState(false)
  const [reason, setReason] = useState('')
  const [deleting, setDeleting] = useState(false)
  const [version, setVersion] = useState(0)

  useEffect(() => {
    let active = true
    if (!id) return
    getPharmacyOverview(id)
      .then((d) => active && setData(d))
      .catch((e) => active && setError(proErrorMessage(e, t)))
    return () => {
      active = false
    }
  }, [id, t, version])

  const run = async (action: () => Promise<void>) => {
    setBusy(true)
    setError(null)
    setDone(null)
    try {
      await action()
      setDone(ta.done)
    } catch (e) {
      setError(proErrorMessage(e, t))
    }
    setBusy(false)
  }
  const backup = (save: (b: PharmacyBackup) => Promise<void>) => run(async () => save(await exportPharmacy(data!.pharmacy_id)))

  const suspended = data?.state === 'suspended'

  return (
    <ProPage title={data?.name ?? ta.name} subtitle={tp.readOnly} icon={Store} back="/admin/pharmacies">
      {error && <Alert kind="error">{error}</Alert>}
      {done && <Alert kind="success">{done}</Alert>}
      {!data ? (
        !error && (
          <p role="status" className="inline-flex items-center gap-2 text-slate">
            <LoaderCircle size={18} aria-hidden="true" className="motion-safe:animate-spin" />
            {t.common.loading}
          </p>
        )
      ) : (
        <>
          <section className="flex flex-col gap-1 rounded-card bg-white p-4 text-sm">
            <p className="inline-flex items-center gap-2 font-semibold">
              {suspended && <Ban size={16} aria-hidden="true" />}
              {ta[data.state]}
              {data.ends_at && (
                <span className="font-normal text-slate">
                  · {ta.endsAt} <DayText day={data.ends_at.slice(0, 10)} />
                </span>
              )}
            </p>
            {data.suspended_reason && <p className="text-warn-ink">{data.suspended_reason}</p>}
            <p className="text-slate">
              {data.quartier}
              {data.address && ` · ${data.address}`} · {ta.registered} <DayText day={data.created_at.slice(0, 10)} />
            </p>
            {data.phone && (
              <p>
                <Phone value={data.phone} />
              </p>
            )}
            <dl className="mt-2 flex flex-wrap gap-x-6 gap-y-1">
              {(['sales', 'items', 'customers', 'suppliers', 'purchases'] as const).map((k) => (
                <div key={k} className="flex gap-2">
                  <dt className="text-slate">{tp[k]}</dt>
                  <dd className="font-bold">
                    <Num value={data.counts[k]} />
                  </dd>
                </div>
              ))}
            </dl>
          </section>

          <section className="rounded-card bg-white p-4">
            <h2 className="text-lg">{ta.members}</h2>
            <ul className="divide-y divide-edge text-sm">
              {data.members.map((m) => (
                <li key={m.user_id} className="py-2">
                  <Link to={`/admin/accounts/${m.user_id}`} className="font-semibold underline">
                    <bdi>{m.name}</bdi>
                  </Link>{' '}
                  ({roleLabel(m.role)}
                  {m.status === 'pending' && ` · ${tp.pending}`}) <bdi className="text-slate">{m.email}</bdi>
                </li>
              ))}
            </ul>
          </section>

          <details className="rounded-card bg-white">
            <summary className="flex min-h-12 cursor-pointer items-center px-4 font-bold">{tp.recentSales}</summary>
            {data.recent_sales.length === 0 ? (
              <p className="border-t border-edge p-4 text-sm text-slate">{ta.none0}</p>
            ) : (
              <ul className="divide-y divide-edge border-t border-edge text-sm">
                {data.recent_sales.map((s) => (
                  <li key={s.id} className="flex flex-wrap items-center gap-x-3 px-4 py-2">
                    <bdi className="min-w-0 flex-1 font-semibold">{s.medicine}</bdi>
                    <span>
                      × <Num value={s.quantity} />
                    </span>
                    {s.amount !== null && <Price value={s.amount} />}
                    <span className="w-full text-slate">
                      <DayText day={s.sold_at.slice(0, 10)} /> · <TimeOfDay iso={s.sold_at} />
                      {s.seller && (
                        <>
                          {' · '}
                          <bdi>{s.seller}</bdi>
                        </>
                      )}
                    </span>
                  </li>
                ))}
              </ul>
            )}
          </details>

          <details className="rounded-card bg-white">
            <summary className="flex min-h-12 cursor-pointer items-center px-4 font-bold">{tp.stock}</summary>
            {data.stock.length === 0 ? (
              <p className="border-t border-edge p-4 text-sm text-slate">{ta.none0}</p>
            ) : (
              <ul className="divide-y divide-edge border-t border-edge text-sm">
                {data.stock.map((s) => (
                  <li key={s.medicine_id} className="flex gap-3 px-4 py-2">
                    <bdi className="min-w-0 flex-1">{s.medicine}</bdi>
                    <span className="font-bold">
                      <Num value={s.quantity} />
                    </span>
                  </li>
                ))}
              </ul>
            )}
          </details>

          <section className="flex flex-col gap-3 rounded-card bg-white p-4">
            <h2 className="text-lg">{tp.backup}</h2>
            <p className="text-sm text-slate">{tp.backupLead}</p>
            <div className="flex flex-wrap gap-2">
              <Button type="button" variant="secondary" disabled={busy} onClick={() => void backup(saveBackupExcel)}>
                <Download size={16} aria-hidden="true" />
                {tp.backupExcel}
              </Button>
              <Button type="button" variant="secondary" disabled={busy} onClick={() => void backup(saveBackupJson)}>
                <Download size={16} aria-hidden="true" />
                {tp.backupJson}
              </Button>
            </div>
          </section>

          <section className="flex flex-col gap-3 rounded-card bg-white p-4">
            <h2 className="text-lg">{suspended ? ta.unsuspend : ta.suspend}</h2>
            <p className="text-sm text-slate">{tp.suspendLead}</p>
            <TextField label={ta.reason} value={reason} maxLength={300} onChange={(e) => setReason(e.target.value)} />
            <Button
              type="button"
              variant="secondary"
              className="self-start"
              disabled={busy || (!suspended && !reason.trim())}
              onClick={() =>
                void run(async () => {
                  if (suspended) await adminUnsuspend(data.pharmacy_id, reason.trim() || null)
                  else await adminSuspend(data.pharmacy_id, reason.trim())
                  setReason('')
                  setVersion((v) => v + 1)
                })
              }
            >
              {suspended ? <Undo2 size={16} aria-hidden="true" /> : <Ban size={16} aria-hidden="true" />}
              {suspended ? ta.unsuspend : ta.suspend}
            </Button>
          </section>

          <section className="flex flex-col gap-3 rounded-card border-2 border-danger bg-white p-4">
            <h2 className="inline-flex items-center gap-2 text-lg text-danger">
              <TriangleAlert size={20} aria-hidden="true" />
              {tp.dangerTitle}
            </h2>
            <p className="text-sm">{tp.deletePharmacyLead}</p>
            <Button type="button" variant="danger" className="self-start" disabled={busy} onClick={() => setDeleting(true)}>
              <Trash2 size={16} aria-hidden="true" />
              {tp.deletePharmacy}
            </Button>
          </section>

          <ConfirmWordSheet
            open={deleting}
            onClose={() => setDeleting(false)}
            title={tp.deletePharmacy}
            word={data.name}
            exact
            action={tp.deleteForever}
            onConfirm={async () => {
              try {
                const { filesLeft } = await deletePharmacy(data.pharmacy_id, data.name)
                navigate('/admin/pharmacies', { replace: true, state: { deleted: data.name, filesLeft } })
                return null
              } catch (e) {
                return proErrorMessage(e, t)
              }
            }}
          >
            <p className="inline-flex items-start gap-2 rounded-control bg-warn-soft p-3 text-sm font-bold text-warn-ink">
              <TriangleAlert size={18} aria-hidden="true" className="shrink-0" />
              {tp.noUndo}
            </p>
            <p className="text-sm">{tp.deletePharmacyLead}</p>
          </ConfirmWordSheet>
        </>
      )}
    </ProPage>
  )
}
