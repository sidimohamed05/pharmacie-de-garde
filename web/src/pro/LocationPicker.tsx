import { CircleCheck, MapPin } from 'lucide-react'
import { useState } from 'react'
import { Alert, Button, TextField } from '../components/Form'
import { MapPreview } from '../components/MapPreview'
import { useI18n } from '../i18n/context'
import { resolveMapsLink } from '../data'
import { proErrorMessage } from './errors'

export type PickedLocation = { lat: number; lng: number; mapsUrl: string }

/** Resolves a Google Maps link through the resolve-maps-link Edge Function, then asks for confirmation. */
export function LocationPicker({
  value,
  onChange,
}: {
  value: PickedLocation | null
  onChange: (location: PickedLocation | null) => void
}) {
  const { t } = useI18n()
  const [url, setUrl] = useState(value?.mapsUrl ?? '')
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<string | null>(null)
  const [candidate, setCandidate] = useState<PickedLocation | null>(null)

  const resolve = async () => {
    setBusy(true)
    setError(null)
    setCandidate(null)
    try {
      const point = await resolveMapsLink(url.trim())
      setCandidate({ lat: point.lat, lng: point.lng, mapsUrl: url.trim() })
    } catch (error) {
      // The function answers { error: 'no_coordinates' | ... } → translated key.
      setError(proErrorMessage(error, t))
    } finally {
      setBusy(false)
    }
  }

  if (value) {
    return (
      <div className="flex flex-col gap-2">
        <span className="text-sm font-medium">{t.pro.mapsLink}</span>
        <MapPreview lat={value.lat} lng={value.lng} height={160} />
        <div className="flex items-center justify-between gap-3">
          <span className="inline-flex items-center gap-1.5 text-sm font-medium text-teal-dark">
            <CircleCheck size={16} aria-hidden="true" />
            {t.pro.locationConfirmed}
          </span>
          <button
            type="button"
            className="text-sm text-navy underline underline-offset-2"
            onClick={() => {
              setCandidate(null)
              onChange(null)
            }}
          >
            {t.pro.changeLocation}
          </button>
        </div>
      </div>
    )
  }

  return (
    <div className="flex flex-col gap-3">
      <TextField
        label={t.pro.mapsLink}
        type="url"
        dir="ltr"
        inputMode="url"
        placeholder="https://maps.app.goo.gl/…"
        hint={t.pro.mapsHint}
        value={url}
        onChange={(e) => {
          setUrl(e.target.value)
          setCandidate(null)
        }}
      />
      <Button type="button" variant="secondary" onClick={resolve} loading={busy} loadingLabel={t.pro.checking} disabled={!url.trim()}>
        <MapPin size={18} aria-hidden="true" />
        {t.pro.checkLocation}
      </Button>
      {error && <Alert kind="error">{error}</Alert>}
      {candidate && (
        <div className="flex flex-col gap-3 rounded-control border border-teal bg-teal-soft p-3">
          <p className="font-semibold">{t.pro.isThisYours}</p>
          <MapPreview lat={candidate.lat} lng={candidate.lng} />
          <div className="grid gap-2 sm:grid-cols-2">
            <Button type="button" onClick={() => onChange(candidate)}>
              {t.pro.yesThisIsIt}
            </Button>
            <Button
              type="button"
              variant="secondary"
              onClick={() => {
                setCandidate(null)
                setUrl('')
              }}
            >
              {t.pro.notThis}
            </Button>
          </div>
        </div>
      )}
    </div>
  )
}
