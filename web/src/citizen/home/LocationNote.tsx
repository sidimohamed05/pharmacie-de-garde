import { LoaderCircle, LocateFixed } from 'lucide-react'
import { Button } from '../../components/ui/Button'
import type { Geo } from '../../hooks/useGeolocation'
import { useI18n } from '../../i18n/context'

/** While locating: a short status. Without a position: why, and a button to try again. */
export function LocationNote({ geo, onRetry, note }: { geo: Geo; onRetry: () => void; note?: string }) {
  const { t } = useI18n()
  if (geo.state === 'locating') {
    return (
      <p role="status" className="inline-flex items-center gap-2 text-sm text-slate">
        <LoaderCircle size={16} className="animate-spin" aria-hidden="true" />
        {t.home.locating}
      </p>
    )
  }
  if (geo.state === 'ok') return null
  return (
    <div className="flex flex-col items-start gap-2 rounded-card bg-white p-3.5">
      <p className="text-sm text-slate">{note ?? t.home.noLocation}</p>
      <Button variant="soft" icon={LocateFixed} onClick={onRetry}>
        {t.home.enableLocation}
      </Button>
      {geo.state === 'denied' && <p className="text-xs text-slate">{t.home.locationBlocked}</p>}
    </div>
  )
}
