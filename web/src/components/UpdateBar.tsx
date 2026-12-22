import { RefreshCw } from 'lucide-react'
import { useI18n } from '../i18n/context'
import { applyUpdate, useUpdateReady } from '../lib/service-worker'

/** « New version available »: small bar above the bottom bar. Website only (the Android app is updated with a new APK). */
export function UpdateBar() {
  const { t } = useI18n()
  const ready = useUpdateReady()
  if (!ready) return null
  return (
    <div
      role="status"
      className="fixed inset-x-3 bottom-[calc(100px+env(safe-area-inset-bottom))] z-50 mx-auto flex max-w-[454px] items-center gap-3 rounded-control bg-navy py-2 ps-4 pe-2 text-white shadow-fab"
    >
      <RefreshCw size={18} aria-hidden="true" className="shrink-0 text-lime" />
      <p className="min-w-0 flex-1 text-sm font-semibold">{t.update.available}</p>
      <button
        type="button"
        onClick={applyUpdate}
        className="inline-flex h-10 items-center rounded-control bg-lime px-4 text-sm font-bold text-navy focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-white"
      >
        {t.update.action}
      </button>
    </div>
  )
}
