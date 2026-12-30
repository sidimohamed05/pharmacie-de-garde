import { useEffect, useId, useState, type FormEvent } from 'react'
import { Check, CircleX, Clock, PackageCheck, Phone as PhoneIcon, Search, StickyNote, TriangleAlert, type LucideIcon } from 'lucide-react'
import { HolderLine } from '../citizen/HolderLine'
import { Alert, Button, Form } from '../components/Form'
import { useMembership } from './membership'
import { Phone, TimeOfDay } from '../components/Numbers'
import { Plural, Template } from '../components/Template'
import {
  acceptReservation,
  getSaleLocationRule,
  collectReservation,
  getReservationHandovers,
  type ReservationHandover,
  rejectReservation,
  type SaleLocationRule,
  reservationStatusAt,
  type Reservation,
  type ReservationStatus,
} from '../data'
import { useI18n } from '../i18n/context'
import { telUrl } from '../lib/links'
import { reservationErrorMessage } from '../lib/reservationErrors'
import { ExpiryCountdown } from './ExpiryCountdown'
import { isStaleError, type ReservationRequests } from './requests'
import { useRequests } from './shell'
import { saleDeviceToken } from '../lib/saleDevice'
import { SaleLocationNotice } from './SaleLocationNotice'
import { useSaleLocation } from './useSaleLocation'
import { methodTone, useMethods } from './sales/methods'

export type Feedback = { kind: 'success' | 'error' | 'info'; text: string } | null

// A status is a word + an icon, never color alone.
const STATUS_ICON: Record<ReservationStatus, { icon: LucideIcon; className: string }> = {
  pending: { icon: Clock, className: 'text-warn-ink' },
  accepted: { icon: Check, className: 'text-teal-dark' },
  collected: { icon: PackageCheck, className: 'text-teal-dark' },
  rejected: { icon: CircleX, className: 'text-danger' },
  cancelled: { icon: CircleX, className: 'text-slate' },
  expired: { icon: Clock, className: 'text-slate' },
}

/** "dw 4821", "4821", "DW-4821" → "DW-4821". */
function normalizeCode(raw: string): string {
  const compact = raw.toUpperCase().replace(/[^0-9A-Z]/g, '')
  return `DW-${compact.startsWith('DW') ? compact.slice(2) : compact}`
}

function medicineLabel(r: Reservation): string {
  return r.medicine.form ? `${r.medicine.name} · ${r.medicine.form}` : r.medicine.name
}

function RejectForm({ r, onDone, onCancel }: { r: Reservation; onDone: (f: Feedback) => void; onCancel: () => void }) {
  const { t } = useI18n()
  const { act } = useRequests()
  const reasons = Object.values(t.requests.reasons)
  const [choice, setChoice] = useState<string>(reasons[0])
  const [other, setOther] = useState('')
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<string | null>(null)
  const otherId = useId()
  const reason = choice === 'other' ? other.trim() : choice

  const submit = async (event: FormEvent) => {
    event.preventDefault()
    setBusy(true)
    setError(null)
    try {
      await act(() => rejectReservation(r.id, reason))
      onDone({ kind: 'success', text: t.requests.rejectedDone })
    } catch (e) {
      const text = reservationErrorMessage(e, t)
      // Already handled elsewhere: the list has just been reloaded, close this form.
      if (isStaleError(e)) return onDone({ kind: 'info', text })
      setError(text)
      setBusy(false)
    }
  }

  return (
    <Form onSubmit={submit} className="flex flex-col gap-3 rounded-control border border-edge bg-mist p-3">
      <fieldset className="flex flex-col gap-2">
        <legend className="mb-1 text-sm font-semibold">{t.requests.rejectTitle}</legend>
        {[...reasons, 'other'].map((value) => (
          <label key={value} className="flex min-h-11 items-center gap-2 text-sm">
            <input type="radio" name={`reason-${r.id}`} value={value} checked={choice === value} onChange={() => setChoice(value)} className="size-4 accent-navy" />
            {value === 'other' ? t.requests.otherReason : value}
          </label>
        ))}
        {choice === 'other' && (
          <input
            id={otherId}
            aria-label={t.requests.otherReason}
            className="h-11 w-full rounded-control border border-edge bg-white px-3"
            value={other}
            onChange={(e) => setOther(e.target.value)}
            maxLength={200}
            autoFocus
          />
        )}
        <p className="text-xs text-slate">{t.requests.rejectHint}</p>
      </fieldset>
      {error && <Alert kind="error">{error}</Alert>}
      <div className="flex gap-2">
        <Button type="submit" loading={busy} disabled={reason.length < 2}>
          {t.requests.sendReject}
        </Button>
        <Button type="button" variant="secondary" onClick={onCancel}>
          {t.requests.cancel}
        </Button>
      </div>
    </Form>
  )
}

/** Hand-over: the customer's code (or a reason without it), then how it was paid. */
function CollectConfirm({ r, typedCode = '', onDone, onCancel }: { r: Reservation; typedCode?: string; onDone: (f: Feedback) => void; onCancel: () => void }) {
  const { t } = useI18n()
  const { act } = useRequests()
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<string | null>(null)
  const [code, setCode] = useState(typedCode)
  const [noCode, setNoCode] = useState(false)
  const [reason, setReason] = useState('')
  const [method, setMethod] = useState('cash')
  const { methods, name } = useMethods(r.pharmacy.id)
  // Credit needs a customer account: not offered for a reservation.
  const choices = methods.filter((m) => m.enabled && m.code !== 'credit')
  const codeOk = normalizeCode(code) === r.code
  const ready = noCode ? reason.trim().length >= 3 : codeOk
  const codeId = useId()
  // 059: collecting is selling. undefined: the rule is being read.
  const [rule, setRule] = useState<SaleLocationRule | null | undefined>(undefined)
  const [version, setVersion] = useState(0)
  const where = useSaleLocation(r.pharmacy.id, rule)
  useEffect(() => {
    let active = true
    getSaleLocationRule(r.pharmacy.id, saleDeviceToken())
      .then((next) => active && setRule(next))
      .catch(() => active && setRule(null)) // the server still checks
    return () => {
      active = false
    }
  }, [r.pharmacy.id, version])
  const confirm = async (event: FormEvent) => {
    event.preventDefault()
    if (!ready) return
    setBusy(true)
    setError(null)
    const checked = await where.check()
    if (!checked.ok) return setBusy(false)
    try {
      let paid = true
      await act(async () => {
        const result = await collectReservation(r.id, {
          method,
          code: noCode ? null : normalizeCode(code),
          noCodeReason: noCode ? reason.trim() : null,
          location: checked.location,
          device: checked.device,
        })
        paid = result.paid
      })
      onDone(paid ? { kind: 'success', text: t.requests.collectedDone } : { kind: 'info', text: t.requests.collectedNoPrice })
    } catch (e) {
      const text = reservationErrorMessage(e, t)
      // Already handled elsewhere: the list has just been reloaded, close this form.
      if (isStaleError(e)) return onDone({ kind: 'info', text })
      if (!where.refused(e)) setError((e as { message?: string }).message === 'sale_location_required' ? t.pro.errors.sale_location_required : text)
      setVersion((v) => v + 1) // the rule may have changed
      setBusy(false)
    }
  }
  return (
    <Form onSubmit={confirm} className="flex flex-col gap-3 rounded-control border border-teal bg-teal-soft p-3">
      <p className="font-semibold">
        <Template
          text={t.requests.confirmCollect}
          values={{
            boxes: <Plural n={r.quantity} forms={t.tracking.boxes} />,
            medicine: <bdi dir="ltr">{r.medicine.name}</bdi>,
            name: <bdi>{r.customer_name}</bdi>,
          }}
        />
      </p>
      {r.medicine.holder && <HolderLine holder={r.medicine.holder} />}
      <p className="text-sm text-slate">{t.requests.stockNote}</p>

      <div className="flex flex-col gap-1.5">
        <label htmlFor={codeId} className="text-sm font-semibold">
          {noCode ? t.requests.noCodeReason : t.requests.codeLabel}
        </label>
        {noCode ? (
          <input id={codeId} key="reason" className="h-11 w-full rounded-control border border-edge bg-white px-3" value={reason} onChange={(e) => setReason(e.target.value)} maxLength={200} autoFocus />
        ) : (
          <input
            id={codeId}
            key="code"
            dir="ltr"
            autoComplete="off"
            autoCapitalize="characters"
            placeholder="DW-XXXX"
            className="h-11 w-full rounded-control border border-edge bg-white px-3 font-semibold tracking-wider uppercase"
            value={code}
            onChange={(e) => setCode(e.target.value)}
          />
        )}
        {noCode ? (
          <p className="text-xs text-slate">{t.requests.noCodeLogged}</p>
        ) : codeOk ? (
          <p className="flex items-center gap-1 text-xs font-semibold text-teal-dark" role="status">
            <Check size={14} aria-hidden="true" />
            {t.requests.codeOk}
          </p>
        ) : normalizeCode(code).length >= 7 ? (
          <p className="flex items-center gap-1 text-xs font-semibold text-danger" role="status">
            <CircleX size={14} aria-hidden="true" />
            {t.requests.codeBad}
          </p>
        ) : (
          <p className="text-xs text-slate">{t.requests.codeHint}</p>
        )}
        <button type="button" onClick={() => setNoCode((v) => !v)} className="min-h-11 self-start text-sm font-semibold text-teal-dark underline">
          {noCode ? t.requests.withCode : t.requests.withoutCode}
        </button>
      </div>

      {choices.length > 0 && (
        <fieldset className="flex flex-wrap gap-2">
          <legend className="mb-1.5 text-sm font-semibold">{t.requests.method}</legend>
          {choices.map((m) => (
            <label key={m.code} className={`flex min-h-11 items-center gap-2 rounded-control border bg-white px-3 text-sm font-semibold ${method === m.code ? 'border-navy' : 'border-edge'}`}>
              <input type="radio" name={`method-${r.id}`} value={m.code} checked={method === m.code} onChange={() => setMethod(m.code)} className="size-4 accent-navy" />
              {name(m.code)}
            </label>
          ))}
        </fieldset>
      )}
      <SaleLocationNotice rule={rule} state={where} />
      {error && <Alert kind="error">{error}</Alert>}
      <div className="flex gap-2">
        <Button type="submit" loading={busy} disabled={rule === undefined || !ready}>
          <PackageCheck size={18} aria-hidden="true" />
          {t.requests.collected}
        </Button>
        <Button type="button" variant="secondary" onClick={onCancel}>
          {t.requests.cancel}
        </Button>
      </div>
    </Form>
  )
}

function RequestCard({ r, status, onFeedback }: { r: Reservation; status: ReservationStatus; onFeedback: (f: Feedback) => void }) {
  const { t } = useI18n()
  const readOnly = useMembership().membership?.role === 'viewer'
  const { act } = useRequests()
  const [mode, setMode] = useState<'idle' | 'reject' | 'collect'>('idle')
  const [busy, setBusy] = useState(false)
  const done = (f: Feedback) => {
    setMode('idle')
    onFeedback(f)
  }

  const accept = async () => {
    setBusy(true)
    try {
      await act(() => acceptReservation(r.id))
      onFeedback({ kind: 'success', text: t.requests.acceptedDone })
    } catch (e) {
      onFeedback({ kind: isStaleError(e) ? 'info' : 'error', text: reservationErrorMessage(e, t) })
    } finally {
      setBusy(false)
    }
  }

  return (
    <article className={`flex flex-col gap-3 rounded-card border bg-white p-4 ${status === 'pending' ? 'border-teal' : 'border-edge'}`}>
      <div className="flex items-start justify-between gap-3">
        <div className="min-w-0">
          <h4 className="font-semibold">
            <bdi dir="ltr">{medicineLabel(r)}</bdi>
          </h4>
          {r.medicine.holder && <HolderLine holder={r.medicine.holder} className="my-0.5 text-navy" />}
          <p className="text-sm">
            <Plural n={r.quantity} forms={t.tracking.boxes} />
          </p>
        </div>
      </div>

      <div className="flex items-center justify-between gap-3">
        <div className="min-w-0 text-sm">
          <p className="truncate font-medium">
            <bdi>{r.customer_name}</bdi>
          </p>
          <p className="text-slate">
            <Phone value={r.customer_phone} />
          </p>
        </div>
        <a
          href={telUrl(r.customer_phone)}
          aria-label={t.requests.call.replace('{name}', r.customer_name)}
          title={t.requests.call.replace('{name}', r.customer_name)}
          className="flex size-11 shrink-0 items-center justify-center rounded-control border border-edge hover:border-teal hover:bg-teal-soft focus-visible:outline-2 focus-visible:outline-navy"
        >
          <PhoneIcon size={18} aria-hidden="true" className="text-navy" />
        </a>
      </div>

      {r.note && (
        <p className="flex items-start gap-2 rounded-control bg-mist p-2.5 text-sm">
          <StickyNote size={16} aria-hidden="true" className="mt-0.5 shrink-0 text-slate" />
          <span>
            <span className="sr-only">{t.requests.note}: </span>
            <bdi>{r.note}</bdi>
          </span>
        </p>
      )}

      {status === 'pending' && r.expires_at && <ExpiryCountdown iso={r.expires_at} />}

      <p className="flex flex-wrap gap-x-3 text-xs text-slate">
        <Template text={t.requests.receivedAt} values={{ time: <TimeOfDay iso={r.created_at} /> }} />
        {r.expires_at && (
          <span className="font-semibold text-navy">
            <Template text={status === 'pending' ? t.requests.answerBefore : t.requests.heldUntil} values={{ time: <TimeOfDay iso={r.expires_at} /> }} />
          </span>
        )}
      </p>

      {mode === 'reject' ? (
        <RejectForm r={r} onDone={done} onCancel={() => setMode('idle')} />
      ) : mode === 'collect' ? (
        <CollectConfirm r={r} onDone={done} onCancel={() => setMode('idle')} />
      ) : readOnly ? null : (
        <div className="grid grid-cols-2 gap-2">
          {status === 'pending' ? (
            <Button onClick={accept} loading={busy}>
              <Check size={18} aria-hidden="true" />
              {t.requests.accept}
            </Button>
          ) : (
            <Button onClick={() => setMode('collect')}>
              <PackageCheck size={18} aria-hidden="true" />
              {t.requests.collected}
            </Button>
          )}
          <Button variant="secondary" onClick={() => setMode('reject')} disabled={busy}>
            <CircleX size={18} aria-hidden="true" />
            {t.requests.reject}
          </Button>
        </div>
      )}
    </article>
  )
}

function CollectByCode({ accepted, onFeedback }: { accepted: Reservation[]; onFeedback: (f: Feedback) => void }) {
  const { t } = useI18n()
  const inputId = useId()
  const [code, setCode] = useState('')
  const [found, setFound] = useState<{ r: Reservation; code: string } | null>(null)
  const [notFound, setNotFound] = useState(false)

  const find = (event: FormEvent) => {
    event.preventDefault()
    const wanted = normalizeCode(code)
    const match = accepted.find((r) => r.code === wanted) ?? null
    setFound(match && { r: match, code: wanted })
    setNotFound(match === null)
  }

  return (
    <section className="flex flex-col gap-3 rounded-card border border-edge bg-white p-4">
      <Form onSubmit={find} className="flex flex-col gap-1.5">
        <label htmlFor={inputId} className="text-sm font-semibold">
          {t.requests.byCode}
        </label>
        <div className="flex gap-2">
          <input
            id={inputId}
            dir="ltr"
            autoComplete="off"
            autoCapitalize="characters"
            placeholder="DW-XXXX"
            className="h-11 min-w-0 flex-1 rounded-control border border-edge bg-white px-3 font-semibold tracking-wider uppercase"
            value={code}
            onChange={(e) => {
              setCode(e.target.value)
              setNotFound(false)
            }}
          />
          <Button type="submit" variant="secondary" disabled={code.trim().length < 4}>
            <Search size={18} aria-hidden="true" />
            {t.requests.find}
          </Button>
        </div>
      </Form>
      {notFound && <Alert kind="error">{t.requests.codeNotFound}</Alert>}
      {found && (
        <CollectConfirm
          key={found.r.id}
          r={found.r}
          typedCode={found.code}
          onCancel={() => setFound(null)}
          onDone={(f) => {
            setFound(null)
            setCode('')
            onFeedback(f)
          }}
        />
      )}
    </section>
  )
}

/** « Requests » tab of /pro: answer new requests, hand over accepted ones (by code or from the list). */
export function RequestsPanel({ requests }: { requests: ReservationRequests }) {
  const { t } = useI18n()
  const { list, now, soundReady } = requests
  const [feedback, setFeedback] = useState<Feedback>(null)
  const pharmacyId = useMembership().membership?.pharmacy_id
  const { name: methodName } = useMethods(pharmacyId ?? '')
  const [handovers, setHandovers] = useState<Map<string, ReservationHandover>>(new Map())
  // Read again when a hand-over appears in the list.
  const collected = list.state === 'ok' ? list.data.filter((r) => r.status === 'collected').length : 0
  useEffect(() => {
    if (!pharmacyId || collected === 0) return
    let active = true
    getReservationHandovers(pharmacyId)
      .then((rows) => active && setHandovers(new Map(rows.map((h) => [h.id, h]))))
      .catch(() => undefined) // logged by the data layer; the list stays without the details
    return () => {
      active = false
    }
  }, [pharmacyId, collected])

  if (list.state === 'loading') return <p className="text-slate">{t.common.loading}</p>
  if (list.state === 'error') return <Alert kind="error">{t.requests.loadError}</Alert>

  const rows = list.data.map((r) => ({ r, status: reservationStatusAt(r, now) }))
  // Oldest first for the ones waiting: the first one in is the first one answered.
  const pending = rows.filter((x) => x.status === 'pending').reverse()
  const accepted = rows.filter((x) => x.status === 'accepted').reverse()
  const past = rows.filter((x) => x.status !== 'pending' && x.status !== 'accepted')

  return (
    <div className="flex flex-col gap-4">
      {!soundReady && <p className="text-sm text-slate">{t.requests.soundHint}</p>}
      {feedback && <Alert kind={feedback.kind}>{feedback.text}</Alert>}

      {accepted.length > 0 && <CollectByCode accepted={accepted.map((x) => x.r)} onFeedback={setFeedback} />}

      {pending.length === 0 && accepted.length === 0 && <p className="rounded-card border border-edge bg-white p-4 text-slate">{t.requests.empty}</p>}

      {pending.length > 0 && (
        <section className="flex flex-col gap-2" aria-live="polite">
          <h3 className="font-semibold">{t.requests.pending}</h3>
          {pending.map(({ r, status }) => (
            <RequestCard key={r.id} r={r} status={status} onFeedback={setFeedback} />
          ))}
        </section>
      )}

      {accepted.length > 0 && (
        <section className="flex flex-col gap-2">
          <h3 className="font-semibold">{t.requests.accepted}</h3>
          {accepted.map(({ r, status }) => (
            <RequestCard key={r.id} r={r} status={status} onFeedback={setFeedback} />
          ))}
        </section>
      )}

      {past.length > 0 && (
        <details className="rounded-card border border-edge bg-white">
          <summary className="flex min-h-11 cursor-pointer items-center px-4 font-semibold">{t.requests.past}</summary>
          <ul className="divide-y divide-edge border-t border-edge">
            {past.map(({ r, status }) => {
              const { icon: Icon, className } = STATUS_ICON[status]
              const handover = handovers.get(r.id)
              return (
                <li key={r.id} className="flex flex-wrap items-center gap-x-3 gap-y-1.5 px-4 py-2.5 text-sm">
                  <span className="min-w-0 flex-1">
                    <bdi dir="ltr" className="block truncate font-medium">
                      {r.medicine.name}
                    </bdi>
                    <span className="text-xs text-slate">
                      <bdi>{r.customer_name}</bdi> · <TimeOfDay iso={r.created_at} />
                    </span>
                  </span>
                  <span className={`inline-flex shrink-0 items-center gap-1 text-xs font-semibold ${className}`}>
                    <Icon size={14} aria-hidden="true" />
                    {t.tracking.short[status]}
                    {r.returned_at && <span className="text-warn-ink"> · {t.returns.returned}</span>}
                  </span>
                  {handover && handover.methods.length > 0 && (
                    <span className="flex w-full flex-wrap gap-1.5">
                      {handover.methods.map((code) => (
                        <span key={code} className={`rounded-full px-2.5 py-0.5 text-xs font-bold ${methodTone(code)}`}>
                          {methodName(code)}
                        </span>
                      ))}
                    </span>
                  )}
                  {handover?.no_code && (
                    <span className="flex w-full items-start gap-1.5 rounded-control bg-warn-soft p-2 text-xs text-warn-ink">
                      <TriangleAlert size={14} aria-hidden="true" className="mt-0.5 shrink-0" />
                      <span>
                        <span className="block font-semibold">
                          <Template text={t.requests.noCodeMark} values={{ reason: <bdi>{handover.no_code.reason}</bdi> }} />
                        </span>
                        <Template text={t.requests.noCodeBy} values={{ name: <bdi>{handover.no_code.by}</bdi>, time: <TimeOfDay iso={handover.no_code.at} /> }} />
                      </span>
                    </span>
                  )}
                </li>
              )
            })}
          </ul>
        </details>
      )}
    </div>
  )
}
