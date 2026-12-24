import { Save, TriangleAlert } from 'lucide-react'
import { useState, type FormEvent } from 'react'
import { Alert, Button, Form, TextField } from '../components/Form'
import { Template } from '../components/Template'
import { Num } from '../components/Numbers'
import { useI18n } from '../i18n/context'
import { setPharmacySettings, isManagerRole } from '../data'
import { proErrorMessage } from './errors'
import type { Membership } from './membership'

const MIN_RADIUS = 10
const MAX_RADIUS = 5000

/** Owner settings: clock-in radius and demo mode (which skips the distance rule). */
export function SettingsPanel({ membership, onSaved }: { membership: Membership; onSaved: () => void }) {
  const { t } = useI18n()
  const [radius, setRadius] = useState(String(membership.pharmacy.checkin_radius_m))
  const [demo, setDemo] = useState(membership.pharmacy.demo_mode)
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<string | null>(null)
  const [saved, setSaved] = useState(false)

  const value = Number(radius)
  const radiusValid = /^\d+$/.test(radius) && value >= MIN_RADIUS && value <= MAX_RADIUS

  // Viewers (and workers) never see the write controls, whichever page renders this panel.
  if (membership.status !== 'active' || !isManagerRole(membership.role)) return null

  const submit = async (event: FormEvent) => {
    event.preventDefault()
    if (!radiusValid) return
    setBusy(true)
    setError(null)
    setSaved(false)
    try {
      await setPharmacySettings(membership.pharmacy_id, value, demo)
    } catch (error) {
      setBusy(false)
      setError(proErrorMessage(error, t))
      return
    }
    setBusy(false)
    setSaved(true)
    onSaved()
  }

  return (
    <Form onSubmit={submit} className="flex flex-col gap-5 rounded-card border border-edge bg-white p-4">
      <h2 className="font-semibold">{t.presence.settingsTitle}</h2>

      <TextField
        label={t.presence.radiusLabel}
        inputMode="numeric"
        dir="ltr"
        required
        value={radius}
        onChange={(e) => {
          setRadius(e.target.value.replace(/\D/g, '').slice(0, 4))
          setSaved(false)
        }}
        hint={
          <Template
            text={t.presence.radiusHint}
            values={{ min: <Num value={MIN_RADIUS} />, max: <Num value={MAX_RADIUS} />, usual: <Num value={100} /> }}
          />
        }
      />

      <div className="flex flex-col gap-2">
        <div className="flex items-center justify-between gap-4">
          <span id="demo-label" className="text-sm font-medium">
            {t.presence.demoLabel}
          </span>
          <button
            type="button"
            role="switch"
            aria-checked={demo}
            aria-labelledby="demo-label"
            onClick={() => {
              setDemo((d) => !d)
              setSaved(false)
            }}
            className={`relative h-7 w-12 shrink-0 rounded-control border transition-colors ${
              demo ? 'border-navy bg-navy' : 'border-edge bg-mist'
            }`}
          >
            <span
              className={`absolute top-0.5 size-5 rounded-[10px] border border-edge bg-white transition-[inset-inline-start] ${
                demo ? 'start-[calc(100%-1.5rem)]' : 'start-0.5'
              }`}
            />
          </button>
        </div>
        <p className="text-sm text-slate">{t.presence.demoHint}</p>
        {demo && (
          <p className="inline-flex items-start gap-2 text-sm text-warn-ink">
            <TriangleAlert size={16} aria-hidden="true" className="mt-0.5 shrink-0" />
            <span className="text-navy">{t.presence.demoWarning}</span>
          </p>
        )}
      </div>

      {error && <Alert kind="error">{error}</Alert>}
      {saved && <Alert kind="success">{t.presence.settingsSaved}</Alert>}
      <div>
        <Button type="submit" loading={busy} loadingLabel={t.presence.saving} disabled={!radiusValid}>
          <Save size={18} aria-hidden="true" />
          {t.presence.saveSettings}
        </Button>
      </div>
    </Form>
  )
}
