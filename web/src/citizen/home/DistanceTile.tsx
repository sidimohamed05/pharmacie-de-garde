import { MapPin } from 'lucide-react'
import { Num } from '../../components/Numbers'
import { useI18n } from '../../i18n/context'

/** Square tile with the distance (km from 1000 m), or a pin when the distance is unknown. */
export function DistanceTile({ meters, highlight }: { meters: number | null; highlight: boolean }) {
  const { t } = useI18n()
  const tone = highlight ? 'bg-navy text-lime' : 'bg-mist text-(--map-ink,var(--color-navy))'
  if (meters === null) {
    return (
      <div className={`flex size-13 shrink-0 items-center justify-center rounded-2xl ${tone}`}>
        <MapPin size={22} strokeWidth={2.2} aria-hidden="true" />
      </div>
    )
  }
  const km = meters >= 1000
  return (
    <div className={`flex size-13 shrink-0 flex-col items-center justify-center rounded-2xl font-display text-base leading-none font-extrabold ${tone}`}>
      <Num value={km ? meters / 1000 : Math.round(meters)} options={{ maximumFractionDigits: km ? 1 : 0 }} />
      <span className={`mt-1 text-[10px] font-bold ${highlight ? 'text-on-navy' : 'text-slate'}`}>
        {km ? t.units.kilometer : t.units.meter}
      </span>
    </div>
  )
}
