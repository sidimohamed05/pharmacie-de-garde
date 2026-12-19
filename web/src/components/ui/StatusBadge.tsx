import type { ReactNode } from 'react'
import { Check, CircleAlert, CircleX, Moon, type LucideIcon } from 'lucide-react'
import { useI18n } from '../../i18n/context'

/** Medicine availability (never a quantity) and pharmacy opening status. */
export type Status = 'available' | 'low' | 'out' | 'open' | 'closed'

// A status is always a word + an icon, never color alone.
// A closed pharmacy is grey, never red: red is reserved for « out of stock ».
const STYLE: Record<Status, { icon: LucideIcon; pill: string; inline: string }> = {
  available: { icon: Check, pill: 'bg-teal-soft text-teal-dark', inline: 'text-teal-dark' },
  low: { icon: CircleAlert, pill: 'bg-warn-soft text-warn-ink', inline: 'text-warn-ink' },
  out: { icon: CircleX, pill: 'bg-danger-soft text-danger', inline: 'text-danger' },
  open: { icon: Check, pill: 'bg-teal-soft text-teal-dark', inline: 'text-teal-dark' },
  closed: { icon: Moon, pill: 'bg-mist text-slate', inline: 'text-slate' },
}

type Props = {
  status: Status
  /** pill = rounded label (result cards); inline = icon + text in a row (pharmacy list). */
  variant?: 'pill' | 'inline'
  /** Extra text after the word, e.g. « ٣ صيادلة حاضرون ». */
  detail?: ReactNode
}

export function StatusBadge({ status, variant = 'pill', detail }: Props) {
  const { t } = useI18n()
  const { icon: Icon, pill, inline } = STYLE[status]
  const shape = variant === 'pill' ? `rounded-[10px] px-2.5 py-1.5 ${pill}` : inline

  return (
    <span className={`inline-flex items-center gap-1.5 text-xs font-semibold ${shape}`}>
      <Icon size={14} strokeWidth={2.6} aria-hidden="true" />
      <span>
        {t.ui.status[status]}
        {detail && <> · {detail}</>}
      </span>
    </span>
  )
}
