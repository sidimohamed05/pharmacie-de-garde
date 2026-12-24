import { Crown, History, Send } from 'lucide-react'
import { useCallback, useEffect, useState } from 'react'
import { Alert, Button } from '../components/Form'
import { Template } from '../components/Template'
import {
  answerOwnershipTransfer,
  cancelOwnershipTransfer,
  getMembers,
  getMyOwnershipOffers,
  getOwnershipState,
  requestOwnershipTransfer,
  type Member,
  type OwnershipOffer,
  type OwnershipState,
} from '../data'
import { useI18n } from '../i18n/context'
import { proErrorMessage } from './errors'
import { useMembership } from './membership'

const name = (m: Member) => m.profile?.full_name || m.profile?.email || '—'

/**
 * Transfer of the ownership (the original owner proposes to a co-owner, the co-owner accepts) and the journal
 * of the reserved operations. Everything is decided on the server; this only shows and asks.
 */
export function OwnershipPanel({ pharmacyId }: { pharmacyId: string }) {
  const { t } = useI18n()
  const tt = t.pro.transfer
  const { refresh } = useMembership()
  const [state, setState] = useState<OwnershipState | null>(null)
  const [coOwners, setCoOwners] = useState<Member[]>([])
  const [target, setTarget] = useState('')
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<string | null>(null)

  const load = useCallback(async () => {
    const [s, members] = await Promise.all([getOwnershipState(pharmacyId).catch(() => null), getMembers(pharmacyId).catch(() => [])])
    setState(s)
    setCoOwners(members.filter((m) => m.role === 'co_owner' && m.status === 'active'))
  }, [pharmacyId])

  useEffect(() => {
    void load()
  }, [load])

  const run = async (action: () => Promise<void>) => {
    setBusy(true)
    setError(null)
    try {
      await action()
    } catch (e) {
      setError(proErrorMessage(e, t))
    }
    setBusy(false)
    await load()
    await refresh()
  }

  if (!state) return null
  const pending = state.pending

  return (
    <section className="flex flex-col gap-3 rounded-card border border-edge bg-white p-4">
      <h2 className="inline-flex items-center gap-2 text-sm font-semibold text-slate">
        <Crown size={16} aria-hidden="true" />
        {tt.title}
      </h2>
      {error && <Alert kind="error">{error}</Alert>}

      {state.i_am_primary && !pending && (
        <>
          <p className="text-sm text-slate">{tt.text}</p>
          {coOwners.length === 0 ? (
            <p className="text-sm text-slate">{tt.none}</p>
          ) : (
            <div className="flex flex-wrap items-end gap-2">
              <label className="flex min-w-0 flex-1 flex-col gap-1 text-sm font-medium">
                {tt.choose}
                <select value={target} onChange={(e) => setTarget(e.target.value)} className="h-11 rounded-control border border-edge bg-white px-3">
                  <option value="" />
                  {coOwners.map((m) => (
                    <option key={m.user_id} value={m.user_id}>
                      {name(m)}
                    </option>
                  ))}
                </select>
              </label>
              <Button type="button" disabled={!target} loading={busy} loadingLabel={tt.sending} onClick={() => void run(() => requestOwnershipTransfer(pharmacyId, target))}>
                <Send size={18} aria-hidden="true" />
                {tt.send}
              </Button>
            </div>
          )}
        </>
      )}

      {pending && (
        <Alert kind="info">
          <div className="flex flex-col gap-2">
            <Template text={state.i_am_primary ? tt.pending : tt.waiting} values={{ name: <bdi>{pending.to_name || '—'}</bdi> }} />
            {state.i_am_primary && (
              <div>
                <Button type="button" variant="secondary" loading={busy} onClick={() => void run(() => cancelOwnershipTransfer(pharmacyId))}>
                  {tt.cancel}
                </Button>
              </div>
            )}
          </div>
        </Alert>
      )}

      {state.log.length > 0 && (
        <div className="flex flex-col gap-1 border-t border-edge pt-3">
          <h3 className="inline-flex items-center gap-2 text-xs font-semibold text-slate">
            <History size={14} aria-hidden="true" />
            {tt.logTitle}
          </h3>
          <ul className="flex flex-col gap-1 text-xs text-slate">
            {state.log.slice(0, 10).map((l, i) => (
              <li key={`${l.at}-${i}`}>
                {tt.actions[l.action as keyof typeof tt.actions] ?? l.action}
                {l.target && <> · <bdi>{l.target}</bdi></>}
                {' · '}
                <bdi dir="ltr">{l.at.slice(0, 10)}</bdi>
              </li>
            ))}
          </ul>
        </div>
      )}
    </section>
  )
}

/** A transfer waiting for MY answer (shown on top of every page of the pharmacist, across my pharmacies). */
export function OwnershipOffers() {
  const { t } = useI18n()
  const tt = t.pro.transfer
  const { refresh } = useMembership()
  const [offers, setOffers] = useState<OwnershipOffer[]>([])
  const [busy, setBusy] = useState<string | null>(null)
  const [error, setError] = useState<string | null>(null)

  const load = useCallback(() => getMyOwnershipOffers().then(setOffers).catch(() => setOffers([])), [])
  useEffect(() => {
    void load()
  }, [load])

  const answer = async (id: string, accept: boolean) => {
    setBusy(id)
    setError(null)
    try {
      await answerOwnershipTransfer(id, accept)
    } catch (e) {
      setError(proErrorMessage(e, t))
    }
    setBusy(null)
    await load()
    await refresh()
  }

  if (offers.length === 0) return null
  return (
    <div className="flex flex-col gap-2 px-4 pt-3">
      {error && <Alert kind="error">{error}</Alert>}
      {offers.map((o) => (
        <section key={o.transfer_id} className="flex flex-col gap-2 rounded-card border-2 border-navy bg-white p-4">
          <h2 className="inline-flex items-center gap-2 font-bold">
            <Crown size={18} aria-hidden="true" />
            <Template text={tt.offerTitle} values={{ pharmacy: <bdi>{o.pharmacy_name}</bdi> }} />
          </h2>
          <p className="text-sm text-slate">
            <Template text={tt.offerText} values={{ from: <bdi>{o.from_name || '—'}</bdi> }} />
          </p>
          <div className="flex flex-wrap gap-2">
            <Button type="button" loading={busy === o.transfer_id} onClick={() => void answer(o.transfer_id, true)}>
              {tt.accept}
            </Button>
            <Button type="button" variant="secondary" disabled={busy !== null} onClick={() => void answer(o.transfer_id, false)}>
              {tt.decline}
            </Button>
          </div>
        </section>
      ))}
    </div>
  )
}
