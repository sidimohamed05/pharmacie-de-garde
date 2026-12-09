import { ChevronLeft, ChevronRight } from 'lucide-react'
import { Link } from 'react-router'
import { Distance } from '../components/Numbers'
import { useI18n } from '../i18n/context'
import { isQuartier } from '../lib/quartiers'
import { AvailabilityStatus, DemoBadge, OnDutyBadge, OpenStatus } from './Badges'
import { ContactActions } from './ContactActions'
import type { Pharmacy, PharmacyStatus } from './data'

export function PharmacyCard({
  pharmacy,
  status,
  distance,
  medicine,
  medicineId,
  selected,
  onSelect,
}: {
  pharmacy: Pharmacy
  status: PharmacyStatus | undefined
  distance: number | null
  /** Label of the searched medicine, when there is one (the card is then a pharmacy that has it). */
  medicine: string | null
  medicineId: string | null
  selected: boolean
  onSelect: () => void
}) {
  const { t, dir } = useI18n()
  const Chevron = dir === 'rtl' ? ChevronLeft : ChevronRight
  const href = `/p/${pharmacy.id}${medicineId ? `?m=${medicineId}` : ''}`

  return (
    <article
      id={`pharmacy-${pharmacy.id}`}
      className={`flex flex-col gap-3 rounded-lg border p-4 ${selected ? 'border-accent bg-accent-soft' : 'border-line bg-surface'}`}
    >
      {/* The body selects the pharmacy on the map; the name opens its page. */}
      <div
        role="button"
        tabIndex={0}
        aria-pressed={selected}
        onClick={onSelect}
        onKeyDown={(e) => {
          if (e.key === 'Enter' || e.key === ' ') {
            e.preventDefault()
            onSelect()
          }
        }}
        className="flex cursor-pointer flex-col gap-1.5 rounded-md focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-primary"
      >
        <div className="flex items-start justify-between gap-3">
          <Link
            to={href}
            onClick={(e) => e.stopPropagation()}
            className="inline-flex min-w-0 items-center gap-1 font-semibold text-primary underline underline-offset-2"
          >
            <bdi className="truncate">{pharmacy.name}</bdi>
            <Chevron size={16} aria-hidden="true" className="shrink-0" />
          </Link>
          {distance !== null && (
            <span className="shrink-0 text-sm text-fg-muted">
              <Distance meters={distance} />
            </span>
          )}
        </div>
        {(isQuartier(pharmacy.quartier) || pharmacy.is_demo) && (
          <div className="flex flex-wrap items-center gap-2">
            {isQuartier(pharmacy.quartier) && <span className="text-sm text-fg-muted">{t.quartiers[pharmacy.quartier]}</span>}
            {pharmacy.is_demo && <DemoBadge />}
          </div>
        )}
        <div className="flex flex-wrap items-center gap-x-4 gap-y-1">
          <OpenStatus open={status?.is_open ?? false} />
          {status?.on_duty_today && <OnDutyBadge />}
        </div>
        {medicine && <AvailabilityStatus available medicine={medicine} />}
      </div>
      <ContactActions pharmacy={pharmacy} medicine={medicine} />
    </article>
  )
}
