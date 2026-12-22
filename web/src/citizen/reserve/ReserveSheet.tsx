import { useId, useState, type FormEvent } from 'react'
import { CalendarCheck, CircleAlert, Minus, Phone as PhoneIcon, Plus, WifiOff } from 'lucide-react'
import { useNavigate } from 'react-router'
import { Form, PhoneField } from '../../components/Form'
import { Num } from '../../components/Numbers'
import { Template } from '../../components/Template'
import { BottomSheet } from '../../components/ui/BottomSheet'
import { Button, ButtonLink } from '../../components/ui/Button'
import { IconButton } from '../../components/ui/IconButton'
import { RESERVATION_ANSWER_MINUTES, RESERVATION_HOLD_MINUTES, RESERVATION_MAX_QUANTITY, reserveOrQueue } from '../../data'
import { useOnline } from '../../hooks/useOnline'
import { telUrl } from '../../lib/links'
import { useI18n } from '../../i18n/context'
import { reservationErrorMessage } from '../../lib/reservationErrors'
import { isMrPhone, localDigits, toE164 } from '../../lib/phone'
import { readStorage, writeStorage } from '../../lib/storage'

// Name and phone are remembered on this device for the next reservation.
const NAME_KEY = 'dawai.reserve.name'
const PHONE_KEY = 'dawai.reserve.phone'

export type ReserveTarget = {
  /** phone: for « if it's urgent, call » when there is no connection. */
  pharmacy: { id: string; name: string; phone?: string | null }
  medicine: { id: string; name: string; form: string | null }
}

const fieldClass =
  'w-full rounded-control border border-edge bg-mist px-3.5 text-[15px] text-navy placeholder:text-slate focus-visible:border-teal focus-visible:outline-2 focus-visible:outline-teal'

function ReserveForm({ target }: { target: ReserveTarget }) {
  const { t } = useI18n()
  const navigate = useNavigate()
  const ids = { name: useId(), note: useId() }
  const [name, setName] = useState(() => readStorage(NAME_KEY) ?? '')
  const [phone, setPhone] = useState(() => localDigits(readStorage(PHONE_KEY)))
  const [quantity, setQuantity] = useState(1)
  const [note, setNote] = useState('')
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<string | null>(null)
  const online = useOnline()

  const submit = async (event: FormEvent) => {
    event.preventDefault()
    setBusy(true)
    setError(null)
    try {
      // Without a connection (or if it drops while sending): saved on the phone, sent once later.
      const result = await reserveOrQueue(
        { pharmacyId: target.pharmacy.id, medicineId: target.medicine.id, quantity, name: name.trim(), phone: toE164(phone), note },
        { pharmacy: { id: target.pharmacy.id, name: target.pharmacy.name, phone: target.pharmacy.phone ?? null }, medicine: target.medicine },
      )
      writeStorage(NAME_KEY, name.trim())
      writeStorage(PHONE_KEY, phone)
      navigate(result.queued ? '/r' : `/r/${result.id}`)
    } catch (e) {
      setError(reservationErrorMessage(e, t))
      setBusy(false)
    }
  }

  const medicineLabel = target.medicine.form ? `${target.medicine.name} · ${target.medicine.form}` : target.medicine.name

  return (
    <Form onSubmit={submit} className="flex flex-col gap-4">
      <div className="rounded-2xl bg-mist p-3.5">
        <bdi dir="ltr" className="block truncate text-[15px] font-semibold">
          {medicineLabel}
        </bdi>
        <p className="mt-0.5 truncate text-sm text-slate">
          <bdi>{target.pharmacy.name}</bdi>
        </p>
      </div>

      <p className="text-sm text-slate">
        <Template
          text={t.reserve.intro}
          values={{ answer: <Num value={RESERVATION_ANSWER_MINUTES} />, hold: <Num value={RESERVATION_HOLD_MINUTES} /> }}
        />
      </p>

      <div className="flex flex-col gap-1.5">
        <label htmlFor={ids.name} className="text-sm font-semibold">
          {t.reserve.name}
        </label>
        <input
          id={ids.name}
          className={`${fieldClass} h-12`}
          value={name}
          onChange={(e) => setName(e.target.value)}
          placeholder={t.reserve.namePlaceholder}
          autoComplete="name"
          required
          minLength={2}
          maxLength={80}
        />
      </div>

      <PhoneField look="sheet" label={t.reserve.phone} required hint={t.reserve.phoneHint} value={phone} onChange={setPhone} />

      <div className="flex items-center justify-between gap-3">
        <span className="text-sm font-semibold" id={`${ids.name}-qty`}>
          {t.reserve.quantity}
        </span>
        <div className="flex items-center gap-3" role="group" aria-labelledby={`${ids.name}-qty`}>
          <IconButton icon={Minus} label={t.reserve.less} variant="neutral" disabled={quantity <= 1} onClick={() => setQuantity((q) => Math.max(1, q - 1))} />
          <output aria-live="polite" className="min-w-8 text-center font-display text-2xl font-extrabold">
            <Num value={quantity} />
          </output>
          <IconButton
            icon={Plus}
            label={t.reserve.more}
            variant="neutral"
            disabled={quantity >= RESERVATION_MAX_QUANTITY}
            onClick={() => setQuantity((q) => Math.min(RESERVATION_MAX_QUANTITY, q + 1))}
          />
        </div>
      </div>

      <div className="flex flex-col gap-1.5">
        <label htmlFor={ids.note} className="text-sm font-semibold">
          {t.reserve.note}
        </label>
        <textarea
          id={ids.note}
          rows={2}
          maxLength={300}
          className={`${fieldClass} resize-none py-2.5`}
          value={note}
          onChange={(e) => setNote(e.target.value)}
          placeholder={t.reserve.notePlaceholder}
        />
      </div>

      <p className="text-xs text-slate">{t.reserve.noPhoto}</p>

      {!online && (
        <div role="status" className="flex flex-col gap-2.5 rounded-2xl bg-warn-soft p-3.5 text-sm text-warn-ink">
          <p className="flex items-start gap-2 font-medium">
            <WifiOff size={18} aria-hidden="true" className="mt-px shrink-0" />
            {t.offline.reserveOfflineNote}
          </p>
          <p className="font-semibold">{t.offline.urgent}</p>
          {target.pharmacy.phone && (
            <ButtonLink variant="dark" icon={PhoneIcon} href={telUrl(target.pharmacy.phone)} fullWidth>
              {t.offline.callName.replace('{name}', target.pharmacy.name)}
            </ButtonLink>
          )}
        </div>
      )}

      {error && (
        <p role="alert" className="flex items-start gap-2 rounded-control bg-danger-soft p-3 text-sm font-medium text-danger">
          <CircleAlert size={18} aria-hidden="true" className="mt-px shrink-0" />
          {error}
        </p>
      )}

      <Button type="submit" size="lg" fullWidth icon={CalendarCheck} loading={busy} disabled={!isMrPhone(phone) || name.trim().length < 2}>
        {busy ? t.reserve.sending : online ? t.reserve.submit : t.offline.saveForLater}
      </Button>
    </Form>
  )
}

/** Bottom sheet with the reservation form; sends, then opens the tracking screen. */
export function ReserveSheet({ target, onClose }: { target: ReserveTarget | null; onClose: () => void }) {
  const { t } = useI18n()
  return (
    <BottomSheet open={target !== null} onClose={onClose} title={t.reserve.sheetTitle}>
      {/* Remounted for each target: a fresh form, no stale error. */}
      {target && <ReserveForm key={`${target.pharmacy.id}-${target.medicine.id}`} target={target} />}
    </BottomSheet>
  )
}
