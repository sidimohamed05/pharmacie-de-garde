import { BadgeCheck, CalendarX, CircleCheck, Gift, KeyRound, MessageCircle, TriangleAlert, type LucideIcon } from 'lucide-react'
import { useId, useState, type FormEvent } from 'react'
import { Link } from 'react-router'
import { Alert, Button, Form } from '../components/Form'
import { DayText, TimeOfDay } from '../components/Numbers'
import { Plural, Template } from '../components/Template'
import { redeemActivationCode, type MySubscription, type RedeemResult, type SubscriptionStatus, isManagerRole } from '../data'
import { useI18n } from '../i18n/context'
import { whatsappUrl } from '../lib/links'
import { proErrorMessage } from './errors'
import { PaymentPanel } from './PaymentPanel'
import type { Membership } from './membership'
import { useReminder } from './subscription'

const CODE_LENGTH = 12 // XXXX-XXXX-XXXX (023)
// A status is a word + an icon, never color alone.
const LOOK: Record<SubscriptionStatus, { icon: LucideIcon; className: string }> = {
  trial: { icon: Gift, className: 'bg-teal-soft text-teal-dark' },
  paid: { icon: CircleCheck, className: 'bg-teal-soft text-teal-dark' },
  expired: { icon: CalendarX, className: 'bg-warn-soft text-warn-ink' },
}
const compact = (text: string) => text.toUpperCase().replace(/[^0-9A-Z]/g, '')

/** State of the subscription, what has stopped if it ended, and the activation code (owner). */
export function SubscriptionPanel({ s, membership, onActivated }: { s: MySubscription; membership: Membership; onActivated: () => void }) {
  const { t } = useI18n()
  const ts = t.subscription
  const { icon: Icon, className } = LOOK[s.status]
  const expired = s.status === 'expired'
  const owner = isManagerRole(membership.role)
  const day = s.ends_at.slice(0, 10)
  return (
    <>
      <section className="flex flex-col gap-3 rounded-card bg-white p-5">
        <span className={`inline-flex items-center gap-1.5 self-start rounded-[10px] px-2.5 py-1.5 text-sm font-semibold ${className}`}>
          <Icon size={16} aria-hidden="true" />
          {ts[s.status]}
        </span>
        <p className="text-lg font-bold">
          <Template text={expired ? ts.endedOn : ts.endsOn} values={{ date: <DayText day={day} /> }} />
        </p>
        {!expired && (
          <p className="text-slate">
            <Template text={ts.left} values={{ days: <Plural n={s.days_left} forms={ts.days} /> }} />
          </p>
        )}
        {s.verified && (
          <p className="inline-flex items-center gap-1.5 text-sm font-semibold text-teal-dark">
            <BadgeCheck size={16} aria-hidden="true" />
            {t.citizen.verified}
          </p>
        )}
        {expired && (
          <div className="flex flex-col gap-1.5 border-t border-edge pt-3 text-sm">
            <h2 className="text-base">{ts.lostTitle}</h2>
            <ul className="flex list-disc flex-col gap-1 ps-5">
              <li>{ts.lostStock}</li>
              <li>{ts.lostReservations}</li>
              <li>{ts.lostBadge}</li>
            </ul>
            <p className="mt-1 text-slate">{ts.keptText}</p>
          </div>
        )}
      </section>
      {owner ? (
        <>
          <PaymentPanel pharmacyId={membership.pharmacy_id} />
          <CodeForm membership={membership} contactWhatsapp={s.contact_whatsapp} onActivated={onActivated} />
        </>
      ) : (
        <Alert kind="info">{ts.ownerOnly}</Alert>
      )}
    </>
  )
}

/** Second way to renew: a code sent by the Dawaï team (023). The price is shown by the payment form above. */
function CodeForm({ membership, contactWhatsapp, onActivated }: { membership: Membership; contactWhatsapp: string | null; onActivated: () => void }) {
  const { t } = useI18n()
  const ts = t.subscription
  const id = useId()
  const [code, setCode] = useState('')
  const [busy, setBusy] = useState(false)
  const [answer, setAnswer] = useState<RedeemResult | null>(null)
  const [error, setError] = useState<string | null>(null)

  const submit = async (event: FormEvent) => {
    event.preventDefault()
    setBusy(true)
    setAnswer(null)
    setError(null)
    try {
      const result = await redeemActivationCode(membership.pharmacy_id, code)
      setAnswer(result)
      if (result.result === 'ok') {
        setCode('')
        onActivated()
      }
    } catch (e) {
      setError(proErrorMessage(e, t))
    } finally {
      setBusy(false)
    }
  }

  return (
    <Form onSubmit={submit} className="flex flex-col gap-3 rounded-card bg-white p-5">
      <h2 className="text-lg">{ts.pay.orCode}</h2>
      <p className="text-sm">{ts.howTo}</p>
      {contactWhatsapp && (
        <a
          href={whatsappUrl(contactWhatsapp, ts.contactMessage.replace('{name}', membership.pharmacy.name))}
          target="_blank"
          rel="noopener noreferrer"
          className="inline-flex h-11 items-center gap-2 self-start rounded-control border border-edge px-4 font-medium hover:border-teal hover:bg-teal-soft"
        >
          <MessageCircle size={18} aria-hidden="true" />
          {ts.contact}
        </a>
      )}
      <label htmlFor={id} className="text-sm font-semibold">
        {ts.codeLabel}
      </label>
      <div className="flex flex-col gap-2 sm:flex-row">
        <input
          id={id}
          dir="ltr"
          autoComplete="off"
          autoCapitalize="characters"
          spellCheck={false}
          placeholder="XXXX-XXXX-XXXX"
          maxLength={30}
          className="!h-12 min-w-0 shrink-0 rounded-control border border-edge bg-white px-3 text-center text-lg font-semibold tracking-wider uppercase placeholder:text-slate focus-visible:outline-2 sm:flex-1 sm:shrink focus-visible:outline-navy"
          value={code}
          onChange={(e) => {
            setCode(e.target.value)
            setAnswer(null)
          }}
        />
        <Button type="submit" loading={busy} disabled={compact(code).length !== CODE_LENGTH} className="!h-12">
          <KeyRound size={18} aria-hidden="true" />
          {ts.activate}
        </Button>
      </div>
      {error && <Alert kind="error">{error}</Alert>}
      {answer?.result === 'ok' ? (
        <Alert kind="success">
          <Template text={ts.done} values={{ date: <DayText day={answer.ends_at.slice(0, 10)} /> }} />
        </Alert>
      ) : (
        answer && (
          <Alert kind="error">
            {answer.result === 'too_many_attempts' ? (
              <Template text={ts.errors.too_many_attempts} values={{ time: <TimeOfDay iso={answer.retry_at} /> }} />
            ) : (
              ts.errors[answer.result]
            )}
            {answer.result === 'wrong_code' && <> {answer.attempts_left > 0 ? <Plural n={answer.attempts_left} forms={ts.attempts} /> : ts.noAttempt}</>}
          </Alert>
        )
      )}
    </Form>
  )
}

/** On the pharmacist home: reminder 7, 3 and 1 day before the end (owner), or « it has ended » (everyone). */
export function SubscriptionNotice({ s, owner }: { s: MySubscription; owner: boolean }) {
  const { t } = useI18n()
  const ts = t.subscription
  const { step, dismiss } = useReminder(owner ? s : null)
  const expired = s.status === 'expired'
  if (!expired && step === null) return null
  const urgent = expired || step === 1
  return (
    <section role="status" aria-label={ts.title} className={`flex flex-col gap-3 rounded-[20px] p-4 ${urgent ? 'border-2 border-warn-ink bg-warn-soft' : 'bg-warn-soft'}`}>
      <div className="flex items-start gap-2.5 text-sm">
        {expired ? <CalendarX size={20} aria-hidden="true" className="shrink-0 text-warn-ink" /> : <TriangleAlert size={20} aria-hidden="true" className="shrink-0 text-warn-ink" />}
        <p className="font-semibold">
          {expired ? (
            owner ? (
              <>
                {ts.expired}. {ts.lostStock} {ts.lostReservations}
              </>
            ) : (
              ts.expiredWorker
            )
          ) : (
            <Template text={s.status === 'trial' ? ts.remindTrial : ts.remind} values={{ days: <Plural n={s.days_left} forms={ts.days} /> }} />
          )}
        </p>
      </div>
      {owner && (
        <div className="flex flex-wrap gap-2">
          <Link
            to="/pro/subscription"
            className="inline-flex h-11 items-center rounded-control bg-navy px-4 text-sm font-bold text-white focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-navy"
          >
            {ts.renew}
          </Link>
          {!expired && (
            <button type="button" onClick={dismiss} className="inline-flex h-11 items-center rounded-control border border-navy/30 px-4 text-sm font-bold hover:bg-navy/10">
              {ts.later}
            </button>
          )}
        </div>
      )}
    </section>
  )
}
