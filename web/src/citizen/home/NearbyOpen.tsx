import { LoaderCircle, Navigation } from 'lucide-react'
import { Link } from 'react-router'
import { Card } from '../../components/ui/Card'
import { Chip, ChipRow, Tag } from '../../components/ui/Chip'
import { VerifiedBadge } from '../../components/ui/VerifiedBadge'
import { StatusBadge } from '../../components/ui/StatusBadge'
import type { Pharmacy } from '../../data'
import type { Geo } from '../../hooks/useGeolocation'
import type { usePharmacyFilters } from '../../hooks/usePharmacyFilters'
import { useI18n } from '../../i18n/context'
import { directionsUrl } from '../../lib/links'
import { QuartierFilter } from '../QuartierFilter'
import { DistanceTile } from './DistanceTile'
import { LocationNote } from './LocationNote'
import { isQuartier } from '../../lib/quartiers'

export type NearbyRow = { pharmacy: Pharmacy; open: boolean; distance: number | null; onDuty: boolean }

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
          <StatusBadge status={row.open ? 'open' : 'closed'} variant="inline" detail={row.onDuty ? t.home.onDuty : undefined} />
          {pharmacy.verified && <VerifiedBadge />}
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
  /** Every open pharmacy is listed (not only the nearest few). */
  showingAll: boolean
  onShowAll: () => void
  filters: ReturnType<typeof usePharmacyFilters>
  /** Map of every pharmacy (also for the « none open » case). */
  mapHref: string
}

/** « Open near you »: nearest open pharmacies, or by name without location. Filters are kept in the address. */
export function NearbyOpen({ rows, error, geo, onRetryLocation, showingAll, onShowAll, filters, mapHref }: Props) {
  const { t } = useI18n()
  const { quartier, openOnly, onDuty } = filters
  const narrowed = quartier !== null || onDuty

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
        {openOnly && <StatusBadge status="closed" />}
        <p className="text-sm">{narrowed ? (openOnly ? t.citizen.filters.noneOpen : t.citizen.filters.none) : openOnly ? t.home.noOpen : t.citizen.empty.noPharmacies}</p>
        {narrowed && (
          <button type="button" onClick={() => filters.set({ q: null, duty: null })} className="min-h-11 text-sm font-semibold text-teal-dark underline underline-offset-2">
            {t.citizen.filters.clear}
          </button>
        )}
        {narrowed && openOnly && (
          <button type="button" onClick={() => filters.set({ all: '1' })} className="min-h-11 text-sm font-semibold text-teal-dark underline underline-offset-2">
            {t.citizen.empty.showClosedToo}
          </button>
        )}
        {!narrowed && (
          <Link to={mapHref} className="text-sm font-semibold text-teal-dark underline underline-offset-2">
            {t.home.showAll}
          </Link>
        )}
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
          {openOnly ? t.home.nearbyTitle : t.citizen.filters.listTitle}
        </h2>
        {!showingAll && (
          <button type="button" onClick={onShowAll} className="flex min-h-11 items-center text-[13px] font-semibold text-teal-dark">
            {t.home.seeAll}
          </button>
        )}
      </div>
      <ChipRow label={t.citizen.filtersLabel}>
        <Chip selected={openOnly} onClick={() => filters.set({ all: openOnly ? '1' : null })}>
          {t.citizen.filters.openNow}
        </Chip>
        <QuartierFilter
          value={quartier}
          options={filters.quartiers}
          onChange={(value) => filters.set({ q: value })}
          className={quartier ? 'bg-navy text-white' : 'bg-teal-soft text-teal-dark'}
        />
        {filters.hasDuty && (
          <Chip selected={onDuty} onClick={() => filters.set({ duty: onDuty ? null : '1' })}>
            {t.citizen.filters.onDuty}
          </Chip>
        )}
      </ChipRow>
      <LocationNote geo={geo} onRetry={onRetryLocation} />
      {body}
    </section>
  )
}
