import { useEffect, useState } from 'react'
import { Compass, LocateFixed, Map as MapIcon, Navigation2, Square } from 'lucide-react'
import { Distance } from '../components/Numbers'
import { Template } from '../components/Template'
import { Button, ButtonLink } from '../components/ui/Button'
import { Card } from '../components/ui/Card'
import { useCompass } from '../hooks/useCompass'
import { useI18n } from '../i18n/context'
import { bearingDegrees, distanceMeters, type LatLng } from '../lib/geo'
import { mapsAppUrl } from '../lib/links'
import { watchPosition, type PositionFailure, type PositionFix } from '../lib/location'
import { isNativeApp } from '../lib/native'

/** Under this, "you are about there" (GPS in town is rarely better than 20–30 m). */
const ARRIVED_M = 40

const isAndroid = isNativeApp || (typeof navigator !== 'undefined' && /android/i.test(navigator.userAgent))

/**
 * The way to a pharmacy without internet: arrow + distance from the phone's GPS, turned with the
 * compass when the phone has one (otherwise relative to north). Started by a tap: the GPS is only
 * followed while this card is on.
 */
export function WayFinder({ pharmacy }: { pharmacy: { name: string; lat: number; lng: number; maps_url: string | null } }) {
  const { t } = useI18n()
  const [on, setOn] = useState(false)
  const [fix, setFix] = useState<PositionFix | PositionFailure | null>(null)
  const compass = useCompass()

  useEffect(() => {
    if (!on) return
    return watchPosition(setFix)
  }, [on])

  const start = () => {
    setFix(null)
    setOn(true)
    void compass.start() // the iPhone asks its permission from this tap
  }

  const target: LatLng = { lat: pharmacy.lat, lng: pharmacy.lng }
  const here = fix?.ok ? fix.pos : null
  const distance = here ? distanceMeters(here, target) : null
  const bearing = here ? bearingDegrees(here, target) : null
  const arrived = distance !== null && distance <= ARRIVED_M
  // Arrow angle on the screen: with a compass, relative to where the phone points; otherwise to north.
  const angle = bearing === null ? 0 : compass.heading === null ? bearing : bearing - compass.heading
  const point = Math.round((((bearing ?? 0) % 360) + 360) % 360 / 45) % 8
  const maps = mapsAppUrl(pharmacy, isAndroid)

  return (
    <Card className="flex flex-col gap-3">
      <h2 className="font-display text-lg font-extrabold">{t.way.title}</h2>
      {!on ? (
        <>
          <p className="text-sm text-slate">{t.way.hint}</p>
          <Button variant="dark" icon={Navigation2} onClick={start} fullWidth>
            {t.way.start}
          </Button>
        </>
      ) : fix && !fix.ok ? (
        <p role="alert" className="text-sm font-medium text-danger">
          {fix.reason === 'denied' ? t.way.denied : t.way.unavailable}
        </p>
      ) : !here ? (
        <p role="status" className="inline-flex items-center gap-2 text-sm text-slate">
          <LocateFixed size={16} className="animate-pulse" aria-hidden="true" />
          {t.way.locating}
        </p>
      ) : (
        <div className="flex items-center gap-4" aria-live="polite">
          <div
            className="flex size-24 shrink-0 items-center justify-center rounded-full bg-navy text-lime"
            role="img"
            aria-label={arrived ? t.way.here : `${t.way.points[point]}`}
          >
            {arrived ? (
              <LocateFixed size={44} strokeWidth={2.2} aria-hidden="true" />
            ) : (
              // Physical direction: never mirrored in RTL.
              <Navigation2 size={52} strokeWidth={2.2} aria-hidden="true" style={{ transform: `rotate(${angle}deg)`, transition: 'transform 200ms linear' }} />
            )}
          </div>
          <div className="min-w-0">
            <p className="font-display text-2xl leading-tight font-extrabold">
              {arrived ? t.way.here : <Distance meters={distance ?? 0} />}
            </p>
            {!arrived && <p className="text-sm font-semibold">{t.way.points[point]}</p>}
            <p className="mt-1 text-xs text-slate">
              {compass.heading === null ? t.way.noCompass : t.way.withCompass}
            </p>
            {fix?.ok && fix.accuracy > 30 && (
              <p className="mt-0.5 text-xs text-slate">
                <Template text={t.way.accuracy} values={{ distance: <Distance meters={fix.accuracy} /> }} />
              </p>
            )}
          </div>
        </div>
      )}
      <div className="flex flex-wrap gap-2">
        {maps && (
          <ButtonLink variant="soft" icon={MapIcon} href={maps} target={maps.startsWith('geo:') ? undefined : '_blank'} rel="noreferrer" className="flex-1">
            {t.way.openMaps}
          </ButtonLink>
        )}
        {on && (
          <Button variant="ghost" icon={Square} onClick={() => setOn(false)}>
            {t.way.stop}
          </Button>
        )}
      </div>
      <p className="inline-flex items-start gap-1.5 text-xs text-slate">
        <Compass size={14} aria-hidden="true" className="mt-px shrink-0" />
        {t.way.mapsHint}
      </p>
    </Card>
  )
}
