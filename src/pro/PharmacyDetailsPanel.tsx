import { Save } from 'lucide-react'
import { useState, type FormEvent } from 'react'
import { Alert, Button, PhoneField, SelectField, TextField } from '../components/Form'
import { Ltr } from '../components/Numbers'
import { Template } from '../components/Template'
import { useI18n } from '../i18n/context'
import { QUARTIERS } from '../lib/quartiers'
import { supabase } from '../lib/supabase'
import { proErrorMessage } from './errors'
import { LocationPicker, type PickedLocation } from './LocationPicker'
import type { Membership } from './membership'

/** "+22222456789" → "22456789" (the 8 digits typed in PhoneField). */
const localDigits = (value: string | null) => (value ?? '').replace(/^\+222/, '').replace(/\D/g, '').slice(0, 8)

/** Owner: edit name, quartier, address, phone, WhatsApp and location (update_pharmacy, 012). */
export function PharmacyDetailsPanel({ membership, onSaved }: { membership: Membership; onSaved: () => void }) {
  const { t } = useI18n()
  const p = membership.pharmacy
  const [name, setName] = useState(p.name)
  const [quartier, setQuartier] = useState(p.quartier ?? '')
  const [address, setAddress] = useState(p.address ?? '')
  const [phone, setPhone] = useState(localDigits(p.phone))
  const [sameWhatsapp, setSameWhatsapp] = useState(p.whatsapp !== null && p.whatsapp === p.phone)
  const [whatsapp, setWhatsapp] = useState(p.whatsapp === p.phone ? '' : localDigits(p.whatsapp))
  const [location, setLocation] = useState<PickedLocation | null>(
    p.lat !== null && p.lng !== null ? { lat: p.lat, lng: p.lng, mapsUrl: p.maps_url ?? '' } : null,
  )
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<string | null>(null)
  const [saved, setSaved] = useState(false)

  const edited = <T,>(set: (v: T) => void) => (v: T) => {
    set(v)
    setSaved(false)
  }

  const submit = async (event: FormEvent) => {
    event.preventDefault()
    if (!location) {
      setError(t.pro.locationNeeded)
      return
    }
    setBusy(true)
    setError(null)
    setSaved(false)
    const { error } = await supabase.rpc('update_pharmacy', {
      p_pharmacy_id: membership.pharmacy_id,
      p_name: name.trim(),
      p_quartier: quartier,
      p_address: address.trim() || null,
      p_phone: `+222${phone}`,
      p_whatsapp: sameWhatsapp ? `+222${phone}` : whatsapp ? `+222${whatsapp}` : null,
      p_lat: location.lat,
      p_lng: location.lng,
      p_maps_url: location.mapsUrl || null,
    })
    setBusy(false)
    if (error) {
      setError(proErrorMessage(error, t))
      return
    }
    setSaved(true)
    onSaved()
  }

  const prefix = <Ltr>+222</Ltr>

  return (
    <form onSubmit={submit} className="flex flex-col gap-4 rounded-lg border border-line bg-surface p-4">
      <h2 className="font-semibold">{t.pro.details.title}</h2>
      <TextField
        label={t.pro.name}
        required
        minLength={2}
        maxLength={120}
        value={name}
        onChange={(e) => edited(setName)(e.target.value)}
      />
      <SelectField
        label={t.pro.quartier}
        placeholder={t.pro.chooseQuartier}
        required
        value={quartier}
        onChange={(e) => edited(setQuartier)(e.target.value)}
        options={QUARTIERS.map((q) => ({ value: q, label: t.quartiers[q] }))}
      />
      <TextField label={t.pro.address} value={address} onChange={(e) => edited(setAddress)(e.target.value)} />
      <PhoneField
        label={t.pro.phone}
        required
        hint={<Template text={t.pro.phoneHint} values={{ prefix }} />}
        value={phone}
        onChange={edited(setPhone)}
      />
      <label className="inline-flex items-center gap-2 text-sm">
        <input
          type="checkbox"
          checked={sameWhatsapp}
          onChange={(e) => edited(setSameWhatsapp)(e.target.checked)}
          className="size-4 accent-primary"
        />
        {t.pro.sameAsPhone}
      </label>
      {!sameWhatsapp && (
        <PhoneField
          label={t.pro.whatsapp}
          hint={<Template text={t.pro.details.whatsappHint} values={{ prefix }} />}
          value={whatsapp}
          onChange={edited(setWhatsapp)}
        />
      )}
      <LocationPicker value={location} onChange={edited(setLocation)} />
      <p className="text-sm text-fg-muted">{t.pro.details.locationNote}</p>
      {error && <Alert kind="error">{error}</Alert>}
      {saved && <Alert kind="success">{t.pro.details.saved}</Alert>}
      <div>
        <Button type="submit" loading={busy} loadingLabel={t.presence.saving}>
          <Save size={18} aria-hidden="true" />
          {t.pro.details.save}
        </Button>
      </div>
    </form>
  )
}
