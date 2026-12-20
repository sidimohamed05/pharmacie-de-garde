import { Factory } from 'lucide-react'
import { useI18n } from '../i18n/context'

/** "Manufacturer: UNLINK/ Inde", under medicines that have the same name. */
export function HolderLine({ holder, className = 'text-navy' }: { holder: string; className?: string }) {
  const { t } = useI18n()
  return (
    <span className={`flex max-w-full items-center gap-1 text-xs ${className}`}>
      <Factory size={13} aria-hidden="true" className="shrink-0" />
      <span className="shrink-0">{t.medicine.holder}</span>
      <bdi dir="ltr" className="truncate font-semibold">
        {holder}
      </bdi>
    </span>
  )
}
