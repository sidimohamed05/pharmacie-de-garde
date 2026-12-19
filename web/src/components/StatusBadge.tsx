import { CircleCheck, CircleX, type LucideIcon } from 'lucide-react'
import { useI18n } from '../i18n/context'

type Status = 'openNow' | 'closed' | 'unavailable'

// A status is always an icon + a word, never color alone.
const STYLE: Record<Status, { icon: LucideIcon; className: string }> = {
  openNow: { icon: CircleCheck, className: 'text-open' },
  closed: { icon: CircleX, className: 'text-fg-muted' },
  unavailable: { icon: CircleX, className: 'text-closed' },
}

export function StatusBadge({ status }: { status: Status }) {
  const { t } = useI18n()
  const { icon: Icon, className } = STYLE[status]

  return (
    <span className={`inline-flex items-center gap-1.5 text-sm font-medium ${className}`}>
      <Icon size={16} strokeWidth={2} aria-hidden="true" />
      {t.status[status]}
    </span>
  )
}
