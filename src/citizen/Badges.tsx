import { CircleCheck, CircleX, FlaskConical, Moon } from 'lucide-react'
import { useI18n } from '../i18n/context'

// A status is always a word + an icon, never color alone.
// A closed pharmacy is grey (fg-muted), like its map marker; red (closed) is only for
// "unavailable" and "out of stock".

export function OpenStatus({ open }: { open: boolean }) {
  const { t } = useI18n()
  const Icon = open ? CircleCheck : CircleX
  return (
    <span className={`inline-flex items-center gap-1 text-sm font-medium ${open ? 'text-open' : 'text-fg-muted'}`}>
      <Icon size={16} aria-hidden="true" />
      {open ? t.status.openNow : t.status.closed}
    </span>
  )
}

/** Night / weekend duty: information, not a status color. */
export function OnDutyBadge() {
  const { t } = useI18n()
  return (
    <span className="inline-flex items-center gap-1 text-sm text-fg">
      <Moon size={16} aria-hidden="true" className="text-primary" />
      {t.citizen.onDuty}
    </span>
  )
}

export function AvailabilityStatus({ available, medicine }: { available: boolean; medicine?: string }) {
  const { t } = useI18n()
  const Icon = available ? CircleCheck : CircleX
  return (
    <span className={`inline-flex min-w-0 items-center gap-1 text-sm font-medium ${available ? 'text-open' : 'text-closed'}`}>
      <Icon size={16} aria-hidden="true" className="shrink-0" />
      <span className="shrink-0">{available ? t.citizen.available : t.status.unavailable}</span>
      {medicine && (
        <bdi dir="ltr" className="truncate font-normal text-fg-muted">
          {medicine}
        </bdi>
      )}
    </span>
  )
}

/** Demo pharmacy (seed data): a quiet label, not a status. */
export function DemoBadge() {
  const { t } = useI18n()
  return (
    <span className="inline-flex items-center gap-1 rounded-sm border border-line px-1.5 py-px text-xs text-fg-muted">
      <FlaskConical size={12} aria-hidden="true" />
      {t.citizen.demoBadge}
    </span>
  )
}
