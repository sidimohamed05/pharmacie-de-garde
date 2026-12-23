import { useState, type FormEvent } from 'react'
import { Link, Navigate, useNavigate, useSearchParams } from 'react-router'
import { Pencil } from 'lucide-react'
import { useAuth } from '../../auth/context'
import { Alert, Button, Form, PhoneField, SelectField, TextField } from '../../components/Form'
import { Ltr, Phone } from '../../components/Numbers'
import { Template } from '../../components/Template'
import { useI18n } from '../../i18n/context'
import { isMrPhone, toE164 } from '../../lib/phone'
import { QUARTIERS } from '../../lib/quartiers'
import { createPharmacy, savePharmacyDraft, signupInfo, type PharmacyDraft } from '../../data'
import { proErrorMessage } from '../../pro/errors'
import { ProPage } from '../../pro/ProPage'
import { LocationPicker, type PickedLocation } from '../../pro/LocationPicker'
import { rememberActivePharmacy, useMembership } from '../../pro/membership'

/**
 * Creating the pharmacy. What was typed at sign-up (name, district, phone) is shown, not asked again;
 * what is typed here is saved with the account as it goes, so closing the page loses nothing.
 */
export function CreatePharmacy() {
  const { t } = useI18n()
  const navigate = useNavigate()
  const { session } = useAuth()
  const { membership, loading, refresh } = useMembership()
  const [params] = useSearchParams()
  const another = params.get('new') === '1' // a second pharmacy for an account that already has one (037)
  // While creating: the new membership must not redirect to /pro before /pro/created.
  const [submitted, setSubmitted] = useState(false)

  // Read once: later changes of the session (draft saved) must not reset the form.
  const [draft] = useState<PharmacyDraft>(() => signupInfo(session).pharmacy ?? {})
  const [name, setName] = useState(draft.name ?? '')
  const [quartier, setQuartier] = useState(draft.quartier && (QUARTIERS as readonly string[]).includes(draft.quartier) ? draft.quartier : '')
  const [address, setAddress] = useState(draft.address ?? '')
  const [phone, setPhone] = useState(draft.phone ?? '')
  const [sameWhatsapp, setSameWhatsapp] = useState(!draft.whatsapp)
  const [whatsapp, setWhatsapp] = useState(draft.whatsapp ?? '')
  const [location, setLocation] = useState<PickedLocation | null>(
    typeof draft.lat === 'number' && typeof draft.lng === 'number' ? { lat: draft.lat, lng: draft.lng, mapsUrl: draft.maps_url ?? '' } : null,
  )
  // Known from sign-up and valid: shown as a summary, with « edit ».
  const [editing, setEditing] = useState(!(name.trim().length >= 2 && quartier && isMrPhone(phone)))
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<string | null>(null)

  if (!loading && membership && !submitted && !another) return <Navigate to="/pro" replace />

  const current = (changes: Partial<PharmacyDraft> = {}): PharmacyDraft => ({
    name: name.trim(),
    quartier,
    phone,
    whatsapp: sameWhatsapp ? null : whatsapp,
    address: address.trim(),
    ...(location ? { lat: location.lat, lng: location.lng, maps_url: location.mapsUrl } : {}),
    ...changes,
  })
  const keep = (changes?: Partial<PharmacyDraft>) => void savePharmacyDraft(current(changes))

  const submit = async (event: FormEvent) => {
    event.preventDefault()
    if (!location) {
      setError(t.pro.locationNeeded)
      return
    }
    setBusy(true)
    setError(null)
    setSubmitted(true)
    let created: { id: string; name: string; join_code: string }
    try {
      created = await createPharmacy({
        name: name.trim(),
        quartier,
        address: address.trim() || null,
        phone: toE164(phone),
        whatsapp: sameWhatsapp ? toE164(phone) : whatsapp ? toE164(whatsapp) : null,
        lat: location.lat,
        lng: location.lng,
        mapsUrl: location.mapsUrl,
      })
    } catch (error) {
      setBusy(false)
      setSubmitted(false)
      setError(proErrorMessage(error, t))
      keep() // refused (e.g. a wrong number): what was typed stays for the next try
      return
    }
    setBusy(false)
    void savePharmacyDraft(null) // the pharmacy exists: the draft is no longer needed
    // The membership is created with the pharmacy: reload it before leaving.
    rememberActivePharmacy(created.id)
    await refresh()
    navigate('/pro/created', { replace: true, state: created })
  }

  const prefix = <Ltr>+222</Ltr>

  return (
    // Chosen at sign-up: /pro leads back here, so no back arrow (it would loop); settings stay reachable.
    <ProPage
      title={t.pro.createTitle}
      subtitle={editing ? undefined : t.pro.createLocationOnly}
      back={signupInfo(session).role === 'owner' ? null : undefined}
      width="narrow"
    >
      <Form onSubmit={submit} className="flex flex-col gap-4 rounded-card border border-edge bg-white p-5">
        {editing ? (
          <>
            <TextField label={t.pro.name} required minLength={2} maxLength={120} value={name} onChange={(e) => setName(e.target.value)} onBlur={() => keep()} />
            <SelectField
              label={t.pro.quartier}
              placeholder={t.pro.chooseQuartier}
              required
              value={quartier}
              onChange={(e) => {
                setQuartier(e.target.value)
                keep({ quartier: e.target.value })
              }}
              options={QUARTIERS.map((q) => ({ value: q, label: t.quartiers[q] }))}
            />
            <PhoneField
              label={t.pro.phone}
              required
              hint={<Template text={t.pro.phoneHint} values={{ prefix }} />}
              value={phone}
              onChange={setPhone}
              onBlur={() => keep()}
            />
          </>
        ) : (
          <section aria-label={t.pro.createKnown} className="flex items-start justify-between gap-3 rounded-control bg-mist p-4">
            <dl className="flex min-w-0 flex-col gap-1 text-sm">
              <dt className="sr-only">{t.pro.name}</dt>
              <dd className="font-display text-lg font-extrabold break-words">{name}</dd>
              <dt className="sr-only">{t.pro.quartier}</dt>
              <dd className="text-slate">{t.quartiers[quartier as (typeof QUARTIERS)[number]]}</dd>
              <dt className="sr-only">{t.pro.phone}</dt>
              <dd>
                <Phone value={toE164(phone)} />
              </dd>
            </dl>
            <button
              type="button"
              onClick={() => setEditing(true)}
              className="inline-flex min-h-11 shrink-0 items-center gap-1.5 rounded-control border border-edge bg-white px-3 text-sm font-semibold text-navy hover:border-teal focus-visible:outline-2 focus-visible:outline-teal"
            >
              <Pencil size={16} aria-hidden="true" />
              {t.pro.edit}
            </button>
          </section>
        )}
        <LocationPicker
          value={location}
          onChange={(picked) => {
            setLocation(picked)
            if (picked) keep({ lat: picked.lat, lng: picked.lng, maps_url: picked.mapsUrl })
          }}
        />
        <TextField label={t.pro.address} value={address} onChange={(e) => setAddress(e.target.value)} onBlur={() => keep()} />
        <label className="inline-flex items-center gap-2 text-sm">
          <input
            type="checkbox"
            checked={sameWhatsapp}
            onChange={(e) => {
              setSameWhatsapp(e.target.checked)
              keep({ whatsapp: e.target.checked ? null : whatsapp })
            }}
            className="size-4 accent-navy"
          />
          {t.pro.sameAsPhone}
        </label>
        {!sameWhatsapp && (
          <PhoneField
            label={t.pro.whatsapp}
            hint={<Template text={t.pro.phoneHint} values={{ prefix }} />}
            value={whatsapp}
            onChange={setWhatsapp}
            onBlur={() => keep()}
          />
        )}
        {error && <Alert kind="error">{error}</Alert>}
        <Button type="submit" loading={busy} loadingLabel={t.pro.creating}>
          {t.pro.createSubmit}
        </Button>
      </Form>
      <Link to="/pro/join" className="self-center text-sm font-semibold text-teal-dark hover:underline">
        {t.pro.createInsteadJoin}
      </Link>
      <Link to="/pro/settings" className="self-center text-sm font-semibold text-teal-dark hover:underline">
        {t.proNav.settings}
      </Link>
    </ProPage>
  )
}
