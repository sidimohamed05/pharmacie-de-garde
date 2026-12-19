import { LoaderCircle, LocateFixed, MapPin, Navigation } from 'lucide-react'
import { Link } from 'react-router'
import { Num } from '../../components/Numbers'
import { Button } from '../../components/ui/Button'
import { Card } from '../../components/ui/Card'
import { Tag } from '../../components/ui/Chip'
import { StatusBadge } from '../../components/ui/StatusBadge'
import type { Pharmacy } from '../../data'
import type { Geo } from '../../hooks/useGeolocation'
import { useI18n } from '../../i18n/context'
import { directionsUrl } from '../../lib/links'
import { isQuartier } from '../../lib/quartiers'

export type NearbyRow = { pharmacy: Pharmacy; distance: number | null; onDuty: boolean }

function DistanceTile({ meters, highlight }: { meters: number | null; highlight: boolean }) {
  const { t } = useI18n()
  const tone = highlight ? 'bg-navy text-lime' : 'bg-mist text-navy'
  if (meters === null) {
    return (
      <div className={`flex size-13 shrink-0 items-center justify-center rounded-2xl ${tone}`}>
        <MapPin size={22} strokeWidth={2.2} aria-hidden="true" />
      </div>
    )
  }
  const km = meters >= 1000
  return (
    <div className={`flex size-13 shrink-0 flex-col items-center justify-center rounded-2xl font-display text-base leading-none font-extrabold ${tone}`}>
      <Num value={km ? meters / 1000 : Math.round(meters)} options={{ maximumFractionDigits: km ? 1 : 0 }} />
      <span className={`mt-1 text-[10px] font-bold ${highlight ? 'text-on-navy' : 'text-slate'}`}>
        {km ? t.units.kilometer : t.units.meter}
      </span>
    </div>
  )
}

function Row({ row, first }: { row: NearbyRow; first: boolean }) {
  const { t } = useI18n()
  const { pharmacy } = row
  const directions = directionsUrl(pharmacy)
  return (
    <Card padding="sm" className="relative flex items-center gap-3 focus-within:outline-2 focus-within:outline-teal">
      <DistanceTile meters={row.distance} highlight={first} />
      <div className="min-w-0 flex-1">
        <div className="flex items-center gap-2">
          {/* The whole card opens the pharmacy page (stretched link). */}
          <Link to={`/p/${pharmacy.id}`} className="truncate text-[15px] font-semibold outline-none after:absolute after:inset-0 after:rounded-card after:content-['']">
            {pharmacy.name}
          </Link>
          {pharmacy.is_demo && <Tag className="shrink-0 !py-0.5 text-[11px]">{t.citizen.demoBadge}</Tag>}
        </div>
        <div className="mt-1 flex flex-wrap items-center gap-x-2 text-xs text-slate">
          <StatusBadge status="open" variant="inline" detail={row.onDuty ? t.home.onDuty : undefined} />
          {isQuartier(pharmacy.quartier) && <span className="truncate">{t.quartiers[pharmacy.quartier]}</span>}
        </div>
      </div>
      {directions && (
        <a
          href={directions}
          target="_blank"
          rel="noreferrer"
          aria-label={t.home.directionsTo.replace('{name}', pharmacy.name)}
          title={t.home.directionsTo.replace('{name}', pharmacy.name)}
          className="relative z-10 flex size-11 shrink-0 items-center justify-center rounded-control bg-teal-soft text-teal-dark hover:brightness-95 focus-visible:outline-2 focus-visible:outline-teal"
        >
          <Navigation size={20} strokeWidth={2.2} aria-hidden="true" />
        </a>
      )}
    </Card>
  )
}

type Props = {
  rows: NearbyRow[] | null
  error: boolean
  geo: Geo
  onRetryLocation: () => void
  allHref: string
}

/** « Open near you »: nearest open pharmacies, or by name without location. */
export function NearbyOpen({ rows, error, geo, onRetryLocation, allHref }: Props) {
  const { t } = useI18n()

  let locationNote = null
  if (geo.state === 'locating') {
    locationNote = (
      <p role="status" className="inline-flex items-center gap-2 text-sm text-slate">
        <LoaderCircle size={16} className="animate-spin" aria-hidden="true" />
        {t.home.locating}
      </p>
    )
  } else if (geo.state === 'denied' || geo.state === 'unavailable') {
    locationNote = (
      <div className="flex flex-col items-start gap-2 rounded-card bg-white p-3.5">
        <p className="text-sm text-slate">{t.home.noLocation}</p>
        <Button variant="soft" icon={LocateFixed} onClick={onRetryLocation}>
          {t.home.enableLocation}
        </Button>
        {geo.state === 'denied' && <p className="text-xs text-slate">{t.home.locationBlocked}</p>}
      </div>
    )
  }

  let body
  if (error) {
    body = <p className="rounded-card bg-white p-4 text-sm font-medium text-danger">{t.citizen.loadError}</p>
  } else if (!rows) {
    body = (
      <p role="status" className="inline-flex items-center gap-2 py-2 text-sm text-slate">
        <LoaderCircle size={16} className="animate-spin" aria-hidden="true" />
        {t.common.loading}
      </p>
    )
  } else if (rows.length === 0) {
    body = (
      <div className="flex flex-col items-start gap-2 rounded-card bg-white p-4">
        <StatusBadge status="closed" />
        <p className="text-sm">{t.home.noOpen}</p>
        <Link to={allHref} className="text-sm font-semibold text-teal-dark underline underline-offset-2">
          {t.home.showAll}
        </Link>
      </div>
    )
  } else {
    body = (
      <ul className="flex flex-col gap-2.5">
        {rows.map((r, i) => (
          <li key={r.pharmacy.id}>
            <Row row={r} first={i === 0 && r.distance !== null} />
          </li>
        ))}
      </ul>
    )
  }

  return (
    <section aria-labelledby="nearby-title" className="flex flex-col gap-2.5">
      <div className="flex items-baseline justify-between gap-3 px-1">
        <h2 id="nearby-title" className="font-display text-lg font-extrabold">
          {t.home.nearbyTitle}
        </h2>
        <Link to={allHref} className="flex min-h-11 items-center text-[13px] font-semibold text-teal-dark">
          {t.home.seeAll}
        </Link>
      </div>
      {locationNote}
      {body}
    </section>
  )
}
