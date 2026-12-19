import type { LucideIcon } from 'lucide-react'
import { useI18n } from '../../i18n/context'

/**
 * Looks like a button but does nothing yet: dimmed, not focusable, with a « soon » mark.
 * `onDark` for the navy header.
 */
export function ComingSoon({ icon: Icon, label, onDark = false }: { icon: LucideIcon; label: string; onDark?: boolean }) {
  const { t } = useI18n()
  return (
    <span aria-disabled="true" className="relative inline-flex">
      <span
        className={`inline-flex h-11 items-center gap-1.5 rounded-control px-3.5 text-[13px] font-semibold opacity-60 ${
          onDark ? 'border border-white/20 bg-white/8 text-white' : 'bg-teal-soft text-teal-dark'
        }`}
      >
        <Icon size={18} strokeWidth={2} aria-hidden="true" />
        {label}
      </span>
      <span className="absolute -top-2 end-1 rounded-full bg-lime px-1.5 text-[10px] leading-4 font-bold text-navy">{t.home.soon}</span>
    </span>
  )
}
