import { Clock, TriangleAlert } from 'lucide-react'
import { Countdown } from '../components/Numbers'
import { Template } from '../components/Template'
import { useNow } from '../hooks/useNow'
import { useI18n } from '../i18n/context'

const URGENT_MS = 10 * 60_000

/** « The request ends in 12:41 », every second; red with a warning icon in the last 10 minutes. */
export function ExpiryCountdown({ iso }: { iso: string }) {
  const { t } = useI18n()
  const left = Date.parse(iso) - useNow(1000)
  const urgent = left < URGENT_MS
  const Icon = urgent ? TriangleAlert : Clock
  return (
    // role=timer + aria-live off: screen readers do not announce every second.
    <span
      role="timer"
      aria-live="off"
      className={`inline-flex w-fit items-center gap-1.5 rounded-full px-2.5 py-1 text-xs font-bold ${urgent ? 'bg-danger text-white' : 'bg-navy/10 text-navy'}`}
    >
      <Icon size={14} aria-hidden="true" className="shrink-0" />
      <span>
        <Template text={t.proHome.expiresIn} values={{ minutes: <Countdown ms={left} /> }} />
      </span>
    </span>
  )
}
