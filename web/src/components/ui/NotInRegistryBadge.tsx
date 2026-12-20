import { Store } from 'lucide-react'
import { useI18n } from '../../i18n/context'

/** « Not in the national registry »: a medicine added by a pharmacy (026). Word + icon. */
export function NotInRegistryBadge({ className = '' }: { className?: string }) {
  const { t } = useI18n()
  return (
    <span className={`inline-flex max-w-full items-center gap-1 rounded-full bg-warn-soft px-2 py-0.5 text-[11px] font-semibold text-warn-ink ${className}`}>
      <Store size={12} aria-hidden="true" className="shrink-0" />
      <span className="truncate">{t.medicine.notInRegistry}</span>
    </span>
  )
}
