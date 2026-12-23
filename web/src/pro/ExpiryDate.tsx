import { CircleCheck, CircleX, TriangleAlert } from 'lucide-react'
import { DayText, MonthText } from '../components/Numbers'
import { useI18n } from '../i18n/context'
import { isMonthEnd, type ExpiryState } from '../lib/expiry'

/** A box date: « June 2027 » when it is the end of a month (how it is printed), else the full day. */
export function ExpiryDate({ day }: { day: string }) {
  return isMonthEnd(day) ? <MonthText day={`${day.slice(0, 7)}-01`} /> : <DayText day={day} />
}

const LOOK: Record<ExpiryState, { icon: typeof CircleX; className: string }> = {
  expired: { icon: CircleX, className: 'text-danger' },
  soon: { icon: TriangleAlert, className: 'text-warn-ink' },
  ok: { icon: CircleCheck, className: 'text-teal-dark' },
}

/** The state of a batch: a word and an icon, never the colour alone. */
export function ExpiryStateLabel({ state }: { state: ExpiryState }) {
  const { t } = useI18n()
  const { icon: Icon, className } = LOOK[state]
  return (
    <span className={`inline-flex items-center gap-1 text-xs font-semibold ${className}`}>
      <Icon size={14} aria-hidden="true" />
      {t.expiry.states[state]}
    </span>
  )
}
