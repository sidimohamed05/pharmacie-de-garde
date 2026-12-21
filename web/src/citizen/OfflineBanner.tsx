import { WifiOff } from 'lucide-react'
import { Ago } from '../components/Numbers'
import { Template } from '../components/Template'
import { useConnection, useOfflineSavedAt } from '../hooks/useOnline'
import { useI18n } from '../i18n/context'

/**
 * Small bar at the top of citizen screens when there is no connection (or one too weak to answer):
 * the screen shows the copy saved on the phone, and since when. Status = icon + words.
 */
export function OfflineBanner() {
  const { t } = useI18n()
  const { online, stale } = useConnection()
  const savedAt = useOfflineSavedAt(stale)
  if (!stale) return null
  const text = savedAt === null ? t.offline.bannerNothing : online ? t.offline.bannerWeak : t.offline.banner
  return (
    <div
      role="status"
      className="sticky top-0 z-50 border-b border-warn-ink/20 bg-warn-soft pt-[env(safe-area-inset-top)] font-ui text-warn-ink"
    >
      <p className="mx-auto flex max-w-[480px] items-center gap-2 px-4 py-2 text-[13px] leading-snug font-semibold md:max-w-none md:justify-center">
        <WifiOff size={16} strokeWidth={2.4} aria-hidden="true" className="shrink-0" />
        <span>{savedAt ? <Template text={text} values={{ ago: <Ago at={savedAt} /> }} /> : savedAt === null ? text : null}</span>
      </p>
    </div>
  )
}
