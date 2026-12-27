import { useState } from 'react'
import { CircleX, TriangleAlert, Trash2, CalendarClock } from 'lucide-react'
import { Navigate } from 'react-router'
import { Alert, Button } from '../../components/Form'
import { Num } from '../../components/Numbers'
import { discardBatch, getExpiringBatches, subscribeStock, type ExpiringBatch, isManagerRole } from '../../data'
import { useLiveQuery } from '../../hooks/useLiveQuery'
import { useI18n } from '../../i18n/context'
import { proErrorMessage } from '../../pro/errors'
import { ExpiryDate } from '../../pro/ExpiryDate'
import { useMembership } from '../../pro/membership'
import { ProPage } from '../../pro/ProPage'
import { StockAlertExportButton } from '../../pro/StockAlertExportButton'

function Group({ batches, owner, onDiscard, busy }: { batches: ExpiringBatch[]; owner: boolean; onDiscard: (b: ExpiringBatch) => void; busy: number | null }) {
  const { t } = useI18n()
  return (
    <ul className="flex flex-col gap-2">
      {batches.map((b) => {
        const expired = b.state === 'expired'
        const Icon = expired ? CircleX : TriangleAlert
        return (
          <li key={b.id} className="flex items-center gap-3 rounded-[18px] bg-white p-3.5">
            <div className="min-w-0 flex-1">
              <p className="truncate font-semibold">
                <bdi>{b.name}</bdi>
                {b.form && <span className="text-sm font-normal text-slate"> · <bdi>{b.form}</bdi></span>}
              </p>
              <p className={`flex flex-wrap items-center gap-x-2 text-sm font-medium ${expired ? 'text-danger' : 'text-warn-ink'}`}>
                <span className="inline-flex items-center gap-1">
                  <Icon size={16} aria-hidden="true" />
                  {t.expiry.states[b.state]}
                </span>
                <ExpiryDate day={b.expires_on} />
                <span className="text-slate">
                  × <Num value={b.quantity} />
                </span>
              </p>
            </div>
            {owner && expired && (
              <Button type="button" variant="secondary" loading={busy === b.id} loadingLabel={t.expiry.discard} onClick={() => onDiscard(b)}>
                <Trash2 size={16} aria-hidden="true" />
                {t.expiry.discard}
              </Button>
            )}
          </li>
        )
      })}
    </ul>
  )
}

/** /pro/expiry — expired batches and those expiring within 3 months, by date (034). Code-split. */
export default function ExpiryPage() {
  const { t } = useI18n()
  const { membership, loading } = useMembership()
  const pharmacyId = membership && membership.status === 'active' ? membership.pharmacy_id : null
  const q = useLiveQuery(pharmacyId ? `expiry-${pharmacyId}` : null, () => getExpiringBatches(pharmacyId as string), (cb) => subscribeStock(pharmacyId as string, cb))
  const [busy, setBusy] = useState<number | null>(null)
  const [notice, setNotice] = useState<{ kind: 'error' | 'success'; text: string } | null>(null)
  if (loading) return null
  if (!membership || membership.status !== 'active') return <Navigate to="/pro" replace />
  const owner = isManagerRole(membership.role)

  const discard = async (b: ExpiringBatch) => {
    if (!window.confirm(t.expiry.discardConfirm.replace('{boxes}', String(b.quantity)))) return
    setBusy(b.id)
    setNotice(null)
    try {
      await discardBatch(membership.pharmacy_id, b.id)
      setNotice({ kind: 'success', text: t.expiry.discarded })
      await q.reload()
    } catch (e) {
      setNotice({ kind: 'error', text: proErrorMessage(e, t) })
    } finally {
      setBusy(null)
    }
  }

  const all = q.state === 'ok' ? q.data : []
  const byDate = (a: ExpiringBatch, b: ExpiringBatch) => a.expires_on.localeCompare(b.expires_on) || a.id - b.id
  const expired = all.filter((b) => b.state === 'expired').sort(byDate)
  const soon = all.filter((b) => b.state === 'soon').sort(byDate)

  return (
    <ProPage title={t.expiry.pageTitle} subtitle={<bdi>{membership.pharmacy.name}</bdi>} icon={CalendarClock} back="/pro" trail={[{ label: t.proNav.home, to: '/pro' }]} width="narrow">
      <div className="flex flex-col gap-4">
        <p className="text-sm text-slate">{t.expiry.pageIntro}</p>
        <StockAlertExportButton pharmacyId={membership.pharmacy_id} />
        {notice && <Alert kind={notice.kind}>{notice.text}</Alert>}
        {q.state === 'error' && <Alert kind="error">{t.pro.errors.unknown}</Alert>}
        {q.state === 'ok' && all.length === 0 && <Alert kind="success">{t.expiry.none}</Alert>}
        {expired.length > 0 && (
          <section className="flex flex-col gap-2" aria-label={t.expiry.expiredSection}>
            <h2 className="font-display text-lg font-extrabold text-danger">{t.expiry.expiredSection}</h2>
            <p className="text-sm text-slate">{t.expiry.expiredNote}</p>
            <Group batches={expired} owner={owner} onDiscard={discard} busy={busy} />
          </section>
        )}
        {soon.length > 0 && (
          <section className="flex flex-col gap-2" aria-label={t.expiry.soonSection}>
            <h2 className="font-display text-lg font-extrabold">{t.expiry.soonSection}</h2>
            <Group batches={soon} owner={owner} onDiscard={discard} busy={busy} />
          </section>
        )}
      </div>
    </ProPage>
  )
}
