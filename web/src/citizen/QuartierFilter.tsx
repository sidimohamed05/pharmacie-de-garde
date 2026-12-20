import { ChevronDown, MapPin } from 'lucide-react'
import { useI18n } from '../i18n/context'
import type { Quartier } from '../lib/quartiers'

/** Moughataa filter: looks like a chip, opens the phone's own list. `className` = colors. */
export function QuartierFilter({
  value,
  options,
  onChange,
  className,
}: {
  value: Quartier | null
  options: readonly Quartier[]
  onChange: (value: Quartier | null) => void
  className: string
}) {
  const { t } = useI18n()
  return (
    <span
      className={`relative inline-flex h-9 shrink-0 items-center gap-1.5 rounded-full px-3.5 text-[13px] font-semibold whitespace-nowrap focus-within:outline-3 focus-within:outline-offset-2 focus-within:outline-teal ${className}`}
    >
      <MapPin size={15} strokeWidth={2.2} aria-hidden="true" />
      <span aria-hidden="true">{value ? t.quartiers[value] : t.citizen.filters.allQuartiers}</span>
      <ChevronDown size={15} strokeWidth={2.2} aria-hidden="true" />
      {/* On top, invisible: 44 px high like the other chips. */}
      <select
        aria-label={t.citizen.filters.quartier}
        value={value ?? ''}
        onChange={(e) => onChange((e.target.value || null) as Quartier | null)}
        className="absolute inset-x-0 -inset-y-1 cursor-pointer bg-white text-base text-navy opacity-0"
      >
        <option value="">{t.citizen.filters.allQuartiers}</option>
        {options.map((k) => (
          <option key={k} value={k}>
            {t.quartiers[k]}
          </option>
        ))}
      </select>
    </span>
  )
}
