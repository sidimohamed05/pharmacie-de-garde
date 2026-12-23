import { Volume2, VolumeX } from 'lucide-react'
import { useSyncExternalStore } from 'react'
import { useI18n } from '../i18n/context'
import { isGuideMuted, setGuideMuted, subscribeGuideMuted } from '../lib/guide'

/** Mute / unmute the voice guidance; the choice stays on the device. */
export function GuideToggle({ className = '' }: { className?: string }) {
  const { t } = useI18n()
  const muted = useSyncExternalStore(subscribeGuideMuted, isGuideMuted, () => false)
  const label = muted ? t.guide.unmute : t.guide.mute
  const Icon = muted ? VolumeX : Volume2
  return (
    <button
      type="button"
      onClick={() => setGuideMuted(!muted)}
      aria-label={label}
      aria-pressed={muted}
      title={label}
      className={`inline-flex size-11 items-center justify-center rounded-full border border-edge bg-white text-navy ${className}`}
    >
      <Icon size={20} aria-hidden="true" />
    </button>
  )
}
