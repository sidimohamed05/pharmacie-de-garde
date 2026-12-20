import { useState, type FormEvent } from 'react'
import { Navigate, useNavigate } from 'react-router'
import { Alert, Button, PhoneField, SelectField, TextField } from '../../components/Form'
import { Ltr } from '../../components/Numbers'
import { Template } from '../../components/Template'
import { useI18n } from '../../i18n/context'
import { toE164 } from '../../lib/phone'
import { QUARTIERS } from '../../lib/quartiers'
import { createPharmacy } from '../../data'
import { proErrorMessage } from '../../pro/errors'
import { ProPage } from '../../pro/ProPage'
import { LocationPicker, type PickedLocation } from '../../pro/LocationPicker'
import { useMembership } from '../../pro/membership'

export function CreatePharmacy() {
  const { t } = useI18n()
  const navigate = useNavigate()
  const { membership, loading, refresh } = useMembership()
  // While creating: the new membership must not redirect to /pro before /pro/created.
  const [submitted, setSubmitted] = useState(false)

  const [name, setName] = useState('')
  const [quartier, setQuartier] = useState('')
  const [address, setAddress] = useState('')
  const [phone, setPhone] = useState('')
  const [sameWhatsapp, setSameWhatsapp] = useState(true)
  const [whatsapp, setWhatsapp] = useState('')
  const [location, setLocation] = useState<PickedLocation | null>(null)
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<string | null>(null)

  if (!loading && membership && !submitted) return <Navigate to="/pro" replace />

  const submit = async (event: FormEvent) => {
    event.preventDefault()
    if (!location) {
      setError(t.pro.locationNeeded)
      return
    }
    setBusy(true)
    setError(null)
    setSubmitted(true)
    let created: { name: string; join_code: string }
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
      return
    }
    setBusy(false)
    // The membership is created with the pharmacy: reload it before leaving.
    await refresh()
    navigate('/pro/created', { replace: true, state: created })
  }

  const prefix = <Ltr>+222</Ltr>

  return (
    <ProPage title={t.pro.createTitle} width="narrow">
      <form onSubmit={submit} className="flex flex-col gap-4 rounded-card border border-edge bg-white p-5">
        <TextField label={t.pro.name} required minLength={2} maxLength={120} value={name} onChange={(e) => setName(e.target.value)} />
        <SelectField
          label={t.pro.quartier}
          placeholder={t.pro.chooseQuartier}
          required
          value={quartier}
          onChange={(e) => setQuartier(e.target.value)}
          options={QUARTIERS.map((q) => ({ value: q, label: t.quartiers[q] }))}
        />
        <TextField label={t.pro.address} value={address} onChange={(e) => setAddress(e.target.value)} />
        <PhoneField
          label={t.pro.phone}
          required
          hint={<Template text={t.pro.phoneHint} values={{ prefix }} />}
          value={phone}
          onChange={setPhone}
        />
        <label className="inline-flex items-center gap-2 text-sm">
          <input
            type="checkbox"
            checked={sameWhatsapp}
            onChange={(e) => setSameWhatsapp(e.target.checked)}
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
          />
        )}
        <LocationPicker value={location} onChange={setLocation} />
        {error && <Alert kind="error">{error}</Alert>}
        <Button type="submit" loading={busy} loadingLabel={t.pro.creating}>
          {t.pro.createSubmit}
        </Button>
      </form>
    </ProPage>
  )
}
