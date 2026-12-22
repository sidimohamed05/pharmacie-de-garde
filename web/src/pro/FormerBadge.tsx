import { UserMinus } from 'lucide-react'
import { useI18n } from '../i18n/context'

/** « Former staff »: word + icon, never the colour alone. */
export function FormerBadge() {
  const { t } = useI18n()
  return (
    <span className="inline-flex shrink-0 items-center gap-1 rounded-full bg-mist px-2 py-0.5 text-xs font-medium text-slate">
      <UserMinus size={12} aria-hidden="true" />
      {t.pro.formerMembers.badge}
    </span>
  )
}
