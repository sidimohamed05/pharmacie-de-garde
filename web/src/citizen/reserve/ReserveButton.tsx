import { CalendarCheck } from 'lucide-react'
import { useI18n } from '../../i18n/context'

/** Lime « Reserve » button. Sits above a card's full-size link (relative z-10). */
export function ReserveButton({ medicine, pharmacy, onClick, className = '' }: { medicine: string; pharmacy: string; onClick: () => void; className?: string }) {
  const { t } = useI18n()
  return (
    <button
      type="button"
      onClick={onClick}
      aria-label={t.reserve.buttonFor.replace('{medicine}', medicine).replace('{pharmacy}', pharmacy)}
      className={`relative z-10 inline-flex h-11 shrink-0 items-center gap-1.5 rounded-control bg-lime px-4 font-display text-[15px] font-extrabold text-navy hover:brightness-95 focus-visible:outline-3 focus-visible:outline-offset-2 focus-visible:outline-teal ${className}`}
    >
      <CalendarCheck size={18} strokeWidth={2.2} aria-hidden="true" />
      {t.reserve.button}
    </button>
  )
}
