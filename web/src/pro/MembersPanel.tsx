import { CircleCheck, Clock, UserPlus } from 'lucide-react'
import { useCallback, useEffect, useState, type FormEvent } from 'react'
import { Alert, Button, TextField } from '../components/Form'
import { Template } from '../components/Template'
import { useI18n } from '../i18n/context'
import { addWorkerByEmail, approveMember, getMembers, rejectMember, subscribeMembers, type Member } from '../data'
import { proErrorMessage } from './errors'

// Errors are logged by the data layer.
const fetchMembers = (pharmacyId: string): Promise<Member[]> => getMembers(pharmacyId).catch(() => [])

function displayName(m: Member): string {
  return m.profile?.full_name || m.profile?.email || '—'
}

/** Owner view: pending join requests (approve / reject), active team, add by exact email. */
export function MembersPanel({ pharmacyId }: { pharmacyId: string }) {
  const { t } = useI18n()
  const [members, setMembers] = useState<Member[]>([])
  const [busyId, setBusyId] = useState<string | null>(null)
  const [error, setError] = useState<string | null>(null)
  const [email, setEmail] = useState('')
  const [adding, setAdding] = useState(false)
  const [added, setAdded] = useState<string | null>(null)

  const load = useCallback(async () => {
    setMembers(await fetchMembers(pharmacyId))
  }, [pharmacyId])

  useEffect(() => {
    let active = true
    const apply = (list: Member[]) => {
      if (active) setMembers(list)
    }
    fetchMembers(pharmacyId).then(apply)
    // New join requests appear live.
    const unsubscribe = subscribeMembers(pharmacyId, () => void fetchMembers(pharmacyId).then(apply))
    return () => {
      active = false
      unsubscribe()
    }
  }, [pharmacyId])

  const decide = async (userId: string, action: 'approve_member' | 'reject_member') => {
    setBusyId(userId + action)
    setError(null)
    try {
      await (action === 'approve_member' ? approveMember : rejectMember)(pharmacyId, userId)
    } catch (error) {
      setError(proErrorMessage(error, t))
    }
    setBusyId(null)
    await load()
  }

  const addWorker = async (event: FormEvent) => {
    event.preventDefault()
    setAdding(true)
    setError(null)
    setAdded(null)
    let data: { full_name: string | null }
    try {
      data = await addWorkerByEmail(pharmacyId, email.trim())
    } catch (error) {
      setAdding(false)
      setError(proErrorMessage(error, t, { already_member: 'worker_already_member' }))
      return
    }
    setAdding(false)
    setAdded(data.full_name || email.trim())
    setEmail('')
    await load()
  }

  const pending = members.filter((m) => m.status === 'pending')
  const active = members.filter((m) => m.status === 'active')

  return (
    <div className="flex flex-col gap-4">
      {error && <Alert kind="error">{error}</Alert>}

      <section className="flex flex-col gap-3 rounded-lg border border-line bg-surface p-4">
        <h2 className="text-sm font-semibold text-fg-muted">{t.pro.pendingRequests}</h2>
        {pending.length === 0 ? (
          <p className="text-sm text-fg-muted">{t.pro.noPending}</p>
        ) : (
          <ul className="flex flex-col divide-y divide-line">
            {pending.map((m) => (
              <li key={m.user_id} className="flex flex-wrap items-center justify-between gap-3 py-3">
                <div className="flex flex-col">
                  <bdi className="font-medium">{displayName(m)}</bdi>
                  {m.profile?.email && (
                    <bdi dir="ltr" className="text-sm text-fg-muted">
                      {m.profile.email}
                    </bdi>
                  )}
                  <span className="mt-1 inline-flex items-center gap-1 text-xs font-medium text-warning">
                    <Clock size={14} aria-hidden="true" />
                    {t.pro.statusPending}
                  </span>
                </div>
                <div className="flex gap-2">
                  <Button
                    onClick={() => decide(m.user_id, 'approve_member')}
                    loading={busyId === m.user_id + 'approve_member'}
                    disabled={busyId !== null}
                  >
                    {t.pro.approve}
                  </Button>
                  <Button
                    variant="secondary"
                    onClick={() => decide(m.user_id, 'reject_member')}
                    loading={busyId === m.user_id + 'reject_member'}
                    disabled={busyId !== null}
                  >
                    {t.pro.reject}
                  </Button>
                </div>
              </li>
            ))}
          </ul>
        )}
      </section>

      <section className="flex flex-col gap-3 rounded-lg border border-line bg-surface p-4">
        <h2 className="text-sm font-semibold text-fg-muted">{t.pro.team}</h2>
        <ul className="flex flex-col divide-y divide-line">
          {active.map((m) => (
            <li key={m.user_id} className="flex items-center justify-between gap-3 py-2">
              <bdi className="font-medium">{displayName(m)}</bdi>
              <span className="inline-flex items-center gap-1 text-sm text-fg-muted">
                <CircleCheck size={14} aria-hidden="true" className="text-open" />
                {m.role === 'owner' ? t.pro.roleOwner : t.pro.roleWorker}
              </span>
            </li>
          ))}
        </ul>

        <form onSubmit={addWorker} className="flex flex-col gap-3 border-t border-line pt-4">
          <TextField
            label={t.pro.addByEmail}
            type="email"
            dir="ltr"
            autoComplete="off"
            required
            hint={t.pro.addByEmailHint}
            value={email}
            onChange={(e) => setEmail(e.target.value)}
          />
          {added && (
            <Alert kind="success">
              <Template text={t.pro.added} values={{ name: <bdi>{added}</bdi> }} />
            </Alert>
          )}
          <div>
            <Button type="submit" variant="secondary" loading={adding} loadingLabel={t.pro.adding}>
              <UserPlus size={18} aria-hidden="true" />
              {t.pro.add}
            </Button>
          </div>
        </form>
      </section>
    </div>
  )
}
