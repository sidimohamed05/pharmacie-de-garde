import { BadgeCheck, CircleCheck, Clock, History, LogOut, Mail, MessageCircle, UserMinus, UserPlus } from 'lucide-react'
import { useCallback, useEffect, useId, useState, type FormEvent } from 'react'
import { Alert, Button, Form, PhoneField, TextField } from '../components/Form'
import { DateText, Ltr, Phone } from '../components/Numbers'
import { BottomSheet } from '../components/ui/BottomSheet'
import { Template } from '../components/Template'
import { useI18n } from '../i18n/context'
import {
  addWorkerByEmail,
  approveMember,
  getJoinCode,
  getFormerMembers,
  getMembers,
  getTeamPhones,
  inviteByPhone,
  rejectMember,
  removeMember,
  setMemberRole,
  subscribeMembers,
  type FormerMember,
  type Member,
  type TeamPhone,
} from '../data'
import { isMrPhone, localDigits, toE164 } from '../lib/phone'
import { whatsappUrl } from '../lib/links'
import { publicUrl } from '../lib/native'
import { proErrorMessage } from './errors'

// Errors are logged by the data layer.
const fetchMembers = (pharmacyId: string): Promise<Member[]> => getMembers(pharmacyId).catch(() => [])
const fetchPhones = (pharmacyId: string): Promise<Map<string, TeamPhone>> => getTeamPhones(pharmacyId).catch(() => new Map())
const fetchFormer = (pharmacyId: string): Promise<FormerMember[]> => getFormerMembers(pharmacyId).catch(() => [])

/** Digits only (spaces, +, dashes and Arabic-Indic digits allowed): a phone typed in the email box. */
function looksLikePhone(text: string): boolean {
  return /^[\s+().\-0-9\u0660-\u0669\u06F0-\u06F9]+$/.test(text) && /[0-9\u0660-\u0669\u06F0-\u06F9]/.test(text)
}

/**
 * The only visible way to add a worker: the owner types the number, the button opens WhatsApp with a
 * ready message and the join link (a real link: no pop-up blocker). The server only records the number,
 * to show « this is the number you invited » on the request. Nobody is ever added by number.
 * Adding an existing account by exact email stays available behind a small « or add by email » link;
 * a number typed there by mistake is moved to the phone box instead of being refused.
 */
function AddWorker({
  pharmacyId,
  pharmacyName,
  onAdded,
  role = 'worker',
}: {
  pharmacyId: string
  pharmacyName: string
  onAdded: () => Promise<void>
  role?: 'worker' | 'co_owner'
}) {
  const { t } = useI18n()
  const co = role === 'co_owner'
  const phoneId = useId()
  const [phone, setPhone] = useState('')
  const [moved, setMoved] = useState(false)
  const [code, setCode] = useState<string | null>(null)
  const [sent, setSent] = useState<string | null>(null)
  const [error, setError] = useState<string | null>(null)
  const [emailOpen, setEmailOpen] = useState(false)
  const [email, setEmail] = useState('')
  const [adding, setAdding] = useState(false)
  const [added, setAdded] = useState<string | null>(null)
  const [emailError, setEmailError] = useState<string | null>(null)

  useEffect(() => {
    getJoinCode(pharmacyId)
      .then(setCode)
      .catch(() => undefined) // logged by the data layer; the button stays disabled
  }, [pharmacyId])

  const ready = Boolean(code) && isMrPhone(phone)
  const message = code
    ? (co ? t.pro.coOwner.message : t.pro.invitePhone.message).replace('{pharmacy}', pharmacyName).replace('{link}', publicUrl(`/pro/join?code=${encodeURIComponent(code)}`))
    : ''
  const href = ready ? whatsappUrl(toE164(phone), message) : undefined

  /** A number in the email box goes to the phone box (never refused); false stops the email form. */
  const movePhone = (): boolean => {
    if (!looksLikePhone(email)) return true
    setPhone(localDigits(email))
    setEmail('')
    setSent(null)
    setError(null)
    setMoved(true)
    document.getElementById(phoneId)?.focus()
    return false
  }

  const addWorker = async (event: FormEvent) => {
    event.preventDefault()
    setAdding(true)
    setEmailError(null)
    setAdded(null)
    let data: { full_name: string | null }
    try {
      data = await addWorkerByEmail(pharmacyId, email.trim(), role)
    } catch (e) {
      setAdding(false)
      setEmailError(proErrorMessage(e, t, { already_member: 'worker_already_member' }))
      return
    }
    setAdding(false)
    setAdded(data.full_name || email.trim())
    setEmail('')
    await onAdded()
  }

  return (
    <section className="flex flex-col gap-3 rounded-card border border-edge bg-white p-4">
      <h2 className="text-sm font-semibold text-slate">{co ? t.pro.coOwner.inviteTitle : t.pro.invitePhone.title}</h2>
      <p className="text-sm text-slate">{co ? t.pro.coOwner.inviteText : t.pro.invitePhone.text}</p>
      <PhoneField
        id={phoneId}
        label={co ? t.pro.coOwner.phoneLabel : t.pro.invitePhone.label}
        hint={<Template text={t.pro.phoneHint} values={{ prefix: <Ltr>+222</Ltr> }} />}
        value={phone}
        onChange={(digits) => {
          setPhone(digits)
          setSent(null)
          setError(null)
          setMoved(false)
        }}
      />
      {moved && <Alert kind="info">{t.pro.looksLikePhone}</Alert>}
      <a
        href={href}
        target="_blank"
        rel="noopener noreferrer"
        aria-disabled={!ready}
        onClick={(event) => {
          if (!ready) {
            event.preventDefault()
            return
          }
          const number = phone
          setSent(number)
          setMoved(false)
          // Recorded in the background; WhatsApp opens at once whatever happens.
          inviteByPhone(pharmacyId, number, role).catch((e) => setError(proErrorMessage(e, t, { daily_limit_reached: 'invite_daily_limit' })))
        }}
        className={`inline-flex h-11 items-center justify-center gap-2 rounded-control px-4 font-semibold focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-teal ${
          ready ? 'bg-navy text-white hover:bg-navy/90' : 'pointer-events-none bg-mist text-slate'
        }`}
      >
        <MessageCircle size={18} aria-hidden="true" />
        {t.pro.invitePhone.send}
      </a>
      {sent && !error && (
        <Alert kind="success">
          <Template text={t.pro.invitePhone.sent} values={{ phone: <Phone value={toE164(sent)} /> }} />
        </Alert>
      )}
      {error && <Alert kind="error">{error}</Alert>}

      <div className="border-t border-edge pt-3">
        <button
          type="button"
          aria-expanded={emailOpen}
          aria-controls={`${phoneId}-email`}
          onClick={() => setEmailOpen((open) => !open)}
          className="inline-flex items-center gap-1 text-sm font-medium text-teal-dark underline underline-offset-4 hover:text-navy"
        >
          <Mail size={16} aria-hidden="true" />
          {t.pro.orAddByEmail}
        </button>
      </div>
      {emailOpen && (
        <Form id={`${phoneId}-email`} onSubmit={addWorker} beforeCheck={movePhone} className="flex flex-col gap-3">
          <TextField
            label={t.pro.addByEmail}
            type="email"
            dir="ltr"
            autoComplete="off"
            required
            hint={t.pro.addByEmailHint}
            value={email}
            onChange={(e) => {
              setEmail(e.target.value)
              setAdded(null)
              setEmailError(null)
            }}
          />
          {added && (
            <Alert kind="success">
              <Template text={t.pro.added} values={{ name: <bdi>{added}</bdi> }} />
            </Alert>
          )}
          {emailError && <Alert kind="error">{emailError}</Alert>}
          <div>
            <Button type="submit" variant="secondary" loading={adding} loadingLabel={t.pro.adding}>
              <UserPlus size={18} aria-hidden="true" />
              {t.pro.add}
            </Button>
          </div>
        </Form>
      )}
    </section>
  )
}

function displayName(m: Member): string {
  return m.profile?.full_name || m.profile?.email || '—'
}

/** Owner view: add a worker (phone first, email behind a link), pending join requests (approve / reject), active team. */
export function MembersPanel({
  pharmacyId,
  pharmacyName,
  readOnly = false,
  isPrimary = false,
}: {
  pharmacyId: string
  pharmacyName: string
  readOnly?: boolean
  /** The signed-in person is the original owner: promotes, demotes and removes co-owners. */
  isPrimary?: boolean
}) {
  const { t } = useI18n()
  const [members, setMembers] = useState<Member[]>([])
  const [phones, setPhones] = useState<Map<string, TeamPhone>>(new Map())
  const [former, setFormer] = useState<FormerMember[]>([])
  const [busyId, setBusyId] = useState<string | null>(null)
  const [error, setError] = useState<string | null>(null)
  const [removing, setRemoving] = useState<Member | null>(null)
  const [removeBusy, setRemoveBusy] = useState(false)
  const [removed, setRemoved] = useState<{ name: string; checkedOut: boolean } | null>(null)
  const [roleChange, setRoleChange] = useState<{ member: Member; to: 'worker' | 'co_owner' } | null>(null)
  const [roleBusy, setRoleBusy] = useState(false)

  const load = useCallback(async () => {
    const [list, numbers, gone] = await Promise.all([fetchMembers(pharmacyId), fetchPhones(pharmacyId), fetchFormer(pharmacyId)])
    setMembers(list)
    setPhones(numbers)
    setFormer(gone)
  }, [pharmacyId])

  useEffect(() => {
    let active = true
    const apply = ([list, numbers, gone]: [Member[], Map<string, TeamPhone>, FormerMember[]]) => {
      if (!active) return
      setMembers(list)
      setPhones(numbers)
      setFormer(gone)
    }
    const all = () => Promise.all([fetchMembers(pharmacyId), fetchPhones(pharmacyId), fetchFormer(pharmacyId)])
    void all().then(apply)
    // New join requests appear live.
    const unsubscribe = subscribeMembers(pharmacyId, () => void all().then(apply))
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

  const remove = async () => {
    if (!removing) return
    const name = displayName(removing)
    setRemoveBusy(true)
    setError(null)
    setRemoved(null)
    try {
      const result = await removeMember(pharmacyId, removing.user_id)
      setRemoved({ name: result.name || name, checkedOut: result.checked_out })
    } catch (e) {
      setError(proErrorMessage(e, t))
    }
    setRemoveBusy(false)
    setRemoving(null)
    await load()
  }

  const changeRole = async () => {
    if (!roleChange) return
    setRoleBusy(true)
    setError(null)
    try {
      await setMemberRole(pharmacyId, roleChange.member.user_id, roleChange.to)
    } catch (e) {
      setError(proErrorMessage(e, t))
    }
    setRoleBusy(false)
    setRoleChange(null)
    await load()
  }

  const pending = members.filter((m) => m.status === 'pending')
  const active = members.filter((m) => m.status === 'active')

  return (
    <div className="flex flex-col gap-4">
      {error && <Alert kind="error">{error}</Alert>}

      {!readOnly && <AddWorker pharmacyId={pharmacyId} pharmacyName={pharmacyName} onAdded={load} />}
      {isPrimary && <AddWorker pharmacyId={pharmacyId} pharmacyName={pharmacyName} onAdded={load} role="co_owner" />}

      <section className="flex flex-col gap-3 rounded-card border border-edge bg-white p-4">
        <h2 className="text-sm font-semibold text-slate">{t.pro.pendingRequests}</h2>
        {pending.length === 0 ? (
          <p className="text-sm text-slate">{t.pro.noPending}</p>
        ) : (
          <ul className="flex flex-col divide-y divide-edge">
            {pending.map((m) => (
              <li key={m.user_id} className="flex flex-wrap items-center justify-between gap-3 py-3">
                <div className="flex flex-col">
                  <bdi className="font-medium">{displayName(m)}</bdi>
                  {phones.get(m.user_id)?.phone && (
                    <span className="text-sm">
                      <Phone value={phones.get(m.user_id)!.phone!} />
                    </span>
                  )}
                  {m.profile?.email && (
                    <bdi dir="ltr" className="text-sm text-slate">
                      {m.profile.email}
                    </bdi>
                  )}
                  {phones.get(m.user_id)?.invited && (
                    <span className="mt-1 inline-flex items-center gap-1 text-xs font-semibold text-teal-dark">
                      <BadgeCheck size={14} aria-hidden="true" />
                      {t.pro.invitePhone.matches}
                    </span>
                  )}
                  <span className="mt-1 inline-flex items-center gap-1 text-xs font-medium text-warn-ink">
                    <Clock size={14} aria-hidden="true" />
                    {t.pro.statusPending}
                  </span>
                </div>
                <div className={`flex gap-2 ${readOnly ? 'hidden' : ''}`}>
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

      <section className="flex flex-col gap-3 rounded-card border border-edge bg-white p-4">
        <h2 className="text-sm font-semibold text-slate">{t.pro.team}</h2>
        <ul className="flex flex-col divide-y divide-edge">
          {active.map((m) => (
            <li key={m.user_id} className="flex items-center justify-between gap-3 py-2">
              <span className="flex min-w-0 flex-col">
                <bdi className="font-medium">{displayName(m)}</bdi>
                {phones.get(m.user_id)?.phone && (
                  <span className="text-sm text-slate">
                    <Phone value={phones.get(m.user_id)!.phone!} />
                  </span>
                )}
              </span>
              <span className="flex shrink-0 items-center gap-3">
                <span className="inline-flex items-center gap-1 text-sm text-slate">
                  <CircleCheck size={14} aria-hidden="true" className="text-teal-dark" />
                  {m.role === 'owner' ? t.pro.roleOwner : m.role === 'co_owner' ? t.pro.roleCoOwner : t.pro.roleWorker}
                </span>
                {isPrimary && m.role !== 'owner' && (
                  <button
                    type="button"
                    onClick={() => setRoleChange({ member: m, to: m.role === 'co_owner' ? 'worker' : 'co_owner' })}
                    className="inline-flex h-9 items-center gap-1 rounded-control border border-edge px-3 text-sm font-medium text-navy hover:border-teal"
                  >
                    {m.role === 'co_owner' ? t.pro.coOwner.demote : t.pro.coOwner.promote}
                  </button>
                )}
                {!readOnly && m.role !== 'owner' && (m.role === 'worker' || isPrimary) && (
                  <button
                    type="button"
                    onClick={() => {
                      setRemoved(null)
                      setRemoving(m)
                    }}
                    aria-label={t.pro.removeMember.label.replace('{name}', displayName(m))}
                    className="inline-flex h-9 items-center gap-1 rounded-control border border-edge px-3 text-sm font-medium text-danger hover:border-danger"
                  >
                    <UserMinus size={16} aria-hidden="true" />
                    {t.pro.removeMember.button}
                  </button>
                )}
              </span>
            </li>
          ))}
        </ul>
        {removed && (
          <Alert kind="success">
            <Template
              text={removed.checkedOut ? t.pro.removeMember.doneCheckedOut : t.pro.removeMember.done}
              values={{ name: <bdi>{removed.name}</bdi> }}
            />
          </Alert>
        )}
      </section>

      {former.length > 0 && (
        <section className="flex flex-col gap-3 rounded-card border border-edge bg-white p-4">
          <h2 className="inline-flex items-center gap-2 text-sm font-semibold text-slate">
            <History size={16} aria-hidden="true" />
            {t.pro.formerMembers.title}
          </h2>
          <ul className="flex flex-col divide-y divide-edge">
            {former.map((f, i) => (
              <li key={`${f.user_id ?? 'gone'}-${f.at}-${i}`} className="flex flex-col gap-0.5 py-2 text-sm">
                <bdi className="font-medium">{f.name || '—'}</bdi>
                <span className="inline-flex flex-wrap items-center gap-x-2 text-xs text-slate">
                  {f.reason === 'left' ? (
                    <span className="inline-flex items-center gap-1">
                      <LogOut size={12} aria-hidden="true" />
                      {t.pro.formerMembers.left}
                    </span>
                  ) : (
                    <span className="inline-flex items-center gap-1">
                      <UserMinus size={12} aria-hidden="true" />
                      <Template text={t.pro.formerMembers.removedBy} values={{ by: <bdi>{f.by_name || '—'}</bdi> }} />
                    </span>
                  )}
                  <span>·</span>
                  <DateText day={f.at.slice(0, 10)} />
                  {f.back && (
                    <span className="inline-flex items-center gap-1 font-semibold text-teal-dark">
                      <CircleCheck size={12} aria-hidden="true" />
                      {t.pro.formerMembers.back}
                    </span>
                  )}
                </span>
              </li>
            ))}
          </ul>
        </section>
      )}

      <BottomSheet open={roleChange !== null} onClose={() => !roleBusy && setRoleChange(null)} title={roleChange?.to === 'co_owner' ? t.pro.coOwner.promote : t.pro.coOwner.demote}>
        {roleChange && (
          <div className="flex flex-col gap-3">
            <p className="font-semibold">
              <Template
                text={roleChange.to === 'co_owner' ? t.pro.coOwner.promoteConfirm : t.pro.coOwner.demoteConfirm}
                values={{ name: <bdi>{displayName(roleChange.member)}</bdi> }}
              />
            </p>
            <div className="flex flex-wrap gap-2">
              <Button type="button" onClick={() => void changeRole()} loading={roleBusy}>
                {t.pro.coOwner.yes}
              </Button>
              <Button type="button" variant="secondary" disabled={roleBusy} onClick={() => setRoleChange(null)}>
                {t.pro.coOwner.no}
              </Button>
            </div>
          </div>
        )}
      </BottomSheet>

      <BottomSheet open={removing !== null} onClose={() => !removeBusy && setRemoving(null)} title={t.pro.removeMember.title}>
        {removing && (
          <div className="flex flex-col gap-3">
            <p className="font-semibold">
              <Template text={t.pro.removeMember.confirm} values={{ name: <bdi>{displayName(removing)}</bdi> }} />
            </p>
            <p className="text-sm text-slate">{t.pro.removeMember.keep}</p>
            <div className="flex flex-wrap gap-2">
              <Button type="button" onClick={() => void remove()} loading={removeBusy} loadingLabel={t.pro.removeMember.removing} variant="danger">
                <UserMinus size={18} aria-hidden="true" />
                {t.pro.removeMember.yes}
              </Button>
              <Button type="button" variant="secondary" disabled={removeBusy} onClick={() => setRemoving(null)}>
                {t.pro.removeMember.cancel}
              </Button>
            </div>
          </div>
        )}
      </BottomSheet>
    </div>
  )
}
