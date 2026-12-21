import 'leaflet/dist/leaflet.css'
import { CircleCheck, Crosshair, Link2, LoaderCircle, MapPin, TriangleAlert } from 'lucide-react'
import { useState } from 'react'
import { Circle, MapContainer, Marker, useMapEvents } from 'react-leaflet'
import type { LeafletEvent, Marker as LeafletMarker } from 'leaflet'
import { Alert, Button, TextField } from '../components/Form'
import { MapPreview } from '../components/MapPreview'
import { BaseTiles } from '../components/map/BaseTiles'
import { pinIcon } from '../components/map/pins'
import { Distance } from '../components/Numbers'
import { Template } from '../components/Template'
import { useI18n } from '../i18n/context'
import { DataError, resolveMapsLink } from '../data'
import { extractCoordinates, isAllowedUrl, isShortLink } from '../lib/mapsLink'
import { canLocate, currentPosition } from '../lib/location'
import { proErrorMessage } from './errors'

export type PickedLocation = { lat: number; lng: number; mapsUrl: string }

/** Centre of Nouakchott, where the manual pin starts. */
const NOUAKCHOTT = { lat: 18.0858, lng: -15.9785 }
/** Above this (metres) the phone's position is too vague for the check-in radius (100 m by default). */
const WEAK_ACCURACY_M = 60

type Candidate = { lat: number; lng: number; accuracy: number | null; mapsUrl: string }
type Mode = 'gps' | 'pin' | 'link'
type GpsFailure = 'denied' | 'timeout' | 'unavailable' | 'insecure' | 'unsupported'
type Gps = { state: 'idle' } | { state: 'locating' } | { state: 'failed'; reason: GpsFailure }

function TapToMove({ onMove }: { onMove: (lat: number, lng: number) => void }) {
  useMapEvents({ click: (e) => onMove(e.latlng.lat, e.latlng.lng) })
  return null
}

/** Map with a draggable pin (and the accuracy circle of the phone, when known). A tap moves the pin too. */
function PinEditor({ value, onMove, zoom }: { value: Candidate; onMove: (lat: number, lng: number) => void; zoom: number }) {
  return (
    // Leaflet expects LTR. The map is created once; the pin follows the value.
    <div dir="ltr" className="relative z-0 h-64 overflow-hidden rounded-2xl">
      <MapContainer center={[value.lat, value.lng]} zoom={zoom} scrollWheelZoom={false} style={{ height: '100%', width: '100%' }}>
        <BaseTiles night={false} />
        {value.accuracy !== null && (
          <Circle
            center={[value.lat, value.lng]}
            radius={value.accuracy}
            pathOptions={{ color: '#0b7a6e', weight: 1.5, fillColor: '#16B3A3', fillOpacity: 0.15 }}
          />
        )}
        <Marker
          position={[value.lat, value.lng]}
          icon={pinIcon('open', true)}
          draggable
          autoPan
          eventHandlers={{
            dragend: (e: LeafletEvent) => {
              const p = (e.target as LeafletMarker).getLatLng()
              onMove(p.lat, p.lng)
            },
          }}
        />
        <TapToMove onMove={onMove} />
      </MapContainer>
    </div>
  )
}

/**
 * Where the pharmacy is: « my current position » (pin + accuracy circle), a pin placed by hand,
 * or a Google Maps link (optional, never required). Always confirmed on the map before it is used.
 */
export function LocationPicker({
  value,
  onChange,
}: {
  value: PickedLocation | null
  onChange: (location: PickedLocation | null) => void
}) {
  const { t } = useI18n()
  const tl = t.pro.location
  const [mode, setMode] = useState<Mode | null>(null)
  const [candidate, setCandidate] = useState<Candidate | null>(null)
  const [gps, setGps] = useState<Gps>({ state: 'idle' })
  const [url, setUrl] = useState(value?.mapsUrl ?? '')
  const [busy, setBusy] = useState(false)
  const [linkError, setLinkError] = useState<string | null>(null)

  const start = (next: Mode) => {
    setMode(next)
    setLinkError(null)
    if (next === 'gps') locate()
    if (next === 'pin') {
      // From the current place (settings), the last candidate, or the centre of Nouakchott.
      const from = candidate ?? (value ? { ...value, accuracy: null } : null)
      setCandidate({ lat: from?.lat ?? NOUAKCHOTT.lat, lng: from?.lng ?? NOUAKCHOTT.lng, accuracy: null, mapsUrl: '' })
    }
    if (next === 'link') setCandidate(null)
  }

  const locate = () => {
    setCandidate(null)
    if (!window.isSecureContext) return setGps({ state: 'failed', reason: 'insecure' })
    if (!canLocate()) return setGps({ state: 'failed', reason: 'unsupported' })
    setGps({ state: 'locating' })
    void currentPosition({ timeout: 20000, maximumAge: 0 }).then((r) => {
      if (!r.ok) return setGps({ state: 'failed', reason: r.reason })
      setGps({ state: 'idle' })
      setCandidate({ lat: r.pos.lat, lng: r.pos.lng, accuracy: Math.round(r.accuracy), mapsUrl: '' })
    })
  }

  const resolve = async () => {
    const link = url.trim()
    setLinkError(null)
    setCandidate(null)
    // A long link (or a pasted "lat, lng") is read here, at once; only a short link goes to the server.
    if (!isShortLink(link)) {
      const isUrl = /^https?:/i.test(link)
      const point = !isUrl || isAllowedUrl(link) ? extractCoordinates(link) : null
      if (point) setCandidate({ lat: point.lat, lng: point.lng, accuracy: null, mapsUrl: isUrl ? link : '' })
      else setLinkError(proErrorMessage(new DataError('rejected', null, isUrl && !isAllowedUrl(link) ? 'not_google_maps' : 'no_coordinates'), t))
      return
    }
    setBusy(true)
    try {
      const point = await resolveMapsLink(link)
      setCandidate({ lat: point.lat, lng: point.lng, accuracy: null, mapsUrl: link })
    } catch (error) {
      // The function answers { error: 'no_coordinates' | ... } → translated key.
      setLinkError(proErrorMessage(error, t))
    } finally {
      setBusy(false)
    }
  }

  const move = (lat: number, lng: number) =>
    // A moved pin is no longer "the phone's position": the circle goes away.
    setCandidate((c) => (c ? { ...c, lat, lng, accuracy: null } : c))

  const confirm = () => {
    if (!candidate) return
    onChange({ lat: candidate.lat, lng: candidate.lng, mapsUrl: candidate.mapsUrl })
    setMode(null)
    setCandidate(null)
  }

  if (value && mode === null) {
    return (
      <div className="flex flex-col gap-2">
        <span className="text-sm font-medium">{tl.title}</span>
        <MapPreview lat={value.lat} lng={value.lng} height={160} />
        <div className="flex items-center justify-between gap-3">
          <span className="inline-flex items-center gap-1.5 text-sm font-medium text-teal-dark">
            <CircleCheck size={16} aria-hidden="true" />
            {t.pro.locationConfirmed}
          </span>
          <button type="button" className="min-h-11 text-sm text-navy underline underline-offset-2" onClick={() => start('pin')}>
            {t.pro.changeLocation}
          </button>
        </div>
      </div>
    )
  }

  const tabs: { key: Mode; label: string; icon: typeof MapPin }[] = [
    { key: 'gps', label: tl.useMyPosition, icon: Crosshair },
    { key: 'pin', label: tl.placePin, icon: MapPin },
    { key: 'link', label: tl.useLink, icon: Link2 },
  ]
  const weak = candidate?.accuracy != null && candidate.accuracy > WEAK_ACCURACY_M

  return (
    <fieldset className="flex flex-col gap-3">
      <legend className="mb-1 text-sm font-medium">{tl.title}</legend>
      <p className="text-xs text-slate">{tl.intro}</p>
      <div role="group" aria-label={tl.title} className="grid grid-cols-3 gap-2">
        {tabs.map(({ key, label, icon: Icon }) => (
          <button
            key={key}
            type="button"
            aria-pressed={mode === key}
            onClick={() => start(key)}
            className={`flex min-h-16 flex-col items-center justify-center gap-1 rounded-control border px-2 py-2 text-center text-xs font-semibold leading-tight focus-visible:outline-2 focus-visible:outline-teal ${
              mode === key ? 'border-teal bg-teal-soft text-navy' : 'border-edge bg-white text-navy hover:border-teal'
            }`}
          >
            <Icon size={20} aria-hidden="true" className="text-teal-dark" />
            {label}
          </button>
        ))}
      </div>

      {mode === 'gps' && gps.state === 'locating' && (
        <p role="status" className="inline-flex items-center gap-2 text-sm text-slate">
          <LoaderCircle size={16} className="animate-spin" aria-hidden="true" />
          {tl.locating}
        </p>
      )}
      {mode === 'gps' && gps.state === 'failed' && (
        <div className="flex flex-col gap-2">
          <Alert kind="error">
            <span className="block font-semibold">{tl.failed[gps.reason]}</span>
            <span className="block">{tl.fix[gps.reason]}</span>
          </Alert>
          <div className="flex flex-wrap gap-2">
            {gps.reason !== 'unsupported' && gps.reason !== 'insecure' && (
              <Button type="button" variant="secondary" onClick={locate}>
                <Crosshair size={18} aria-hidden="true" />
                {tl.retry}
              </Button>
            )}
            <Button type="button" variant="secondary" onClick={() => start('pin')}>
              <MapPin size={18} aria-hidden="true" />
              {tl.placePinInstead}
            </Button>
          </div>
        </div>
      )}

      {mode === 'link' && (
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
          {linkError && (
            <>
              <Alert kind="error">{linkError}</Alert>
              {/* Whatever went wrong, the pin always works. */}
              <Button type="button" variant="secondary" onClick={() => start('pin')}>
                <MapPin size={18} aria-hidden="true" />
                {tl.placePinInstead}
              </Button>
            </>
          )}
        </div>
      )}

      {candidate && mode !== null && (
        <div className="flex flex-col gap-3 rounded-control border border-teal bg-teal-soft p-3">
          <p className="font-semibold">{t.pro.isThisYours}</p>
          <p className="text-xs text-slate">{tl.dragHint}</p>
          <PinEditor key={mode} value={candidate} onMove={move} zoom={mode === 'pin' && !value && candidate.lat === NOUAKCHOTT.lat ? 13 : 17} />
          {candidate.accuracy !== null && (
            <p className={`inline-flex items-start gap-1.5 text-sm ${weak ? 'font-medium text-warn-ink' : 'text-slate'}`}>
              {weak && <TriangleAlert size={16} aria-hidden="true" className="mt-0.5 shrink-0" />}
              <span>
                <Template text={tl.accuracy} values={{ meters: <Distance meters={candidate.accuracy} /> }} />
                {weak && <> {tl.weakAccuracy}</>}
              </span>
            </p>
          )}
          <Button type="button" onClick={confirm}>
            <CircleCheck size={18} aria-hidden="true" />
            {tl.confirm}
          </Button>
        </div>
      )}

      {value && (
        <button type="button" className="min-h-11 self-start text-sm text-navy underline underline-offset-2" onClick={() => setMode(null)}>
          {tl.keepCurrent}
        </button>
      )}
    </fieldset>
  )
}
