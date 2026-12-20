import { BadgeCheck } from 'lucide-react'
import { useI18n } from '../../i18n/context'

/** « Verified »: a supervisor checked this pharmacy and its subscription is running (023). Word + icon. */
export function VerifiedBadge({ pill = false }: { pill?: boolean }) {
  const { t } = useI18n()
  return (
    <span className={`inline-flex items-center gap-1 text-xs font-semibold text-teal-dark ${pill ? 'rounded-[10px] bg-teal-soft px-2.5 py-1.5' : ''}`}>
      <BadgeCheck size={14} strokeWidth={2.4} aria-hidden="true" />
      {t.citizen.verified}
    </span>
  )
}
