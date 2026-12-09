import { useState, type FormEvent } from 'react'
import { Navigate, useNavigate } from 'react-router'
import { Alert, Button, PhoneField, SelectField, TextField } from '../../components/Form'
import { Ltr } from '../../components/Numbers'
import { Template } from '../../components/Template'
import { useI18n } from '../../i18n/context'
import { QUARTIERS } from '../../lib/quartiers'
import { supabase } from '../../lib/supabase'
import { proErrorMessage } from '../../pro/errors'
import { LocationPicker, type PickedLocation } from '../../pro/LocationPicker'
import { useMembership } from '../../pro/membership'

export function CreatePharmacy() {
  const { t } = useI18n()
  const navigate = useNavigate()
  const { membership, loading } = useMembership()

  const [name, setName] = useState('')
  const [quartier, setQuartier] = useState('')
  const [address, setAddress] = useState('')
  const [phone, setPhone] = useState('')
  const [sameWhatsapp, setSameWhatsapp] = useState(true)
  const [whatsapp, setWhatsapp] = useState('')
  const [location, setLocation] = useState<PickedLocation | null>(null)
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<string | null>(null)

  if (!loading && membership) return <Navigate to="/pro" replace />

  const submit = async (event: FormEvent) => {
    event.preventDefault()
    if (!location) {
      setError(t.pro.locationNeeded)
      return
    }
    setBusy(true)
    setError(null)
    const { data, error } = await supabase.rpc('create_pharmacy', {
      p_name: name.trim(),
      p_quartier: quartier,
      p_address: address.trim() || null,
      p_phone: `+222${phone}`,
      p_whatsapp: sameWhatsapp ? `+222${phone}` : whatsapp ? `+222${whatsapp}` : null,
      p_lat: location.lat,
      p_lng: location.lng,
      p_maps_url: location.mapsUrl,
    })
    setBusy(false)
    if (error) {
      setError(proErrorMessage(error, t))
      return
    }
    const created = data as { name: string; join_code: string }
    navigate('/pro/created', { replace: true, state: created })
  }

  const prefix = <Ltr>+222</Ltr>

  return (
    <main className="mx-auto w-full max-w-xl px-4 py-8">
      <form onSubmit={submit} className="flex flex-col gap-4 rounded-lg border border-line bg-surface p-5">
        <h1 className="text-xl font-semibold">{t.pro.createTitle}</h1>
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
            className="size-4 accent-primary"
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
    </main>
  )
}
