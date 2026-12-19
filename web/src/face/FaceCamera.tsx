import { ArrowLeft, ArrowRight, CircleCheck, Eye, LoaderCircle, RotateCcw, ScanFace, type LucideIcon } from 'lucide-react'
import type { RefObject } from 'react'
import { Num } from '../components/Numbers'
import { useI18n } from '../i18n/context'
import type { Challenge } from './challenge'
import type { FaceView } from './useFaceSession'

// Physical arrows: in the mirrored preview the user's right is the screen's right, in every language.
const CHALLENGE_ICON: Record<Challenge, { icon: LucideIcon; animation: string }> = {
  right: { icon: ArrowRight, animation: 'motion-safe:animate-nudge-right' },
  left: { icon: ArrowLeft, animation: 'motion-safe:animate-nudge-left' },
  blink: { icon: Eye, animation: 'motion-safe:animate-blink' },
  look: { icon: ScanFace, animation: 'motion-safe:animate-pulse' },
}

/** Mirrored camera preview with the current instruction underneath. */
export function FaceCamera({
  videoRef,
  canvasRef,
  view,
}: {
  videoRef: RefObject<HTMLVideoElement | null>
  canvasRef: RefObject<HTMLCanvasElement | null>
  view: FaceView
}) {
  const { t } = useI18n()
  const oneDecimal = { minimumFractionDigits: 1, maximumFractionDigits: 1 } as const

  let icon: { Icon: LucideIcon; className: string } | null = null
  let title = ''
  let detail = ''
  if (view.phase === 'loading') {
    icon = { Icon: LoaderCircle, className: 'text-primary motion-safe:animate-spin' }
    title = t.presence.loadingModels
    detail = t.presence.loadingModelsHint
  } else if (view.failed) {
    icon = { Icon: RotateCcw, className: 'text-warning' }
    title = t.face.challengeFailed
  } else if (view.phase === 'capturing') {
    icon = { Icon: ScanFace, className: 'text-primary motion-safe:animate-pulse' }
    title = t.presence.holdStill
  } else if (view.phase === 'done') {
    icon = { Icon: CircleCheck, className: 'text-open' }
    title = t.face.challengePassed
  } else if (view.current) {
    const { icon: Icon, animation } = CHALLENGE_ICON[view.current]
    icon = { Icon, className: `text-primary ${animation}` }
    title = t.face.challenges[view.current]
  }

  return (
    <div className="overflow-hidden rounded-lg border border-line bg-surface">
      {/* The frame follows the stream's own shape (tall in portrait), so nothing is cropped away. */}
      <div
        className="relative mx-auto max-h-[60dvh] w-full bg-fg"
        style={{ aspectRatio: view.aspect > 0 ? String(view.aspect) : '3 / 4' }}
      >
        {/* Mirrored like a selfie; video and canvas share the same transform. */}
        <video ref={videoRef} playsInline muted className="absolute inset-0 h-full w-full -scale-x-100 object-contain" />
        <canvas ref={canvasRef} className="absolute inset-0 h-full w-full -scale-x-100 object-contain" />
      </div>
      <div className="flex min-h-20 items-center gap-3 border-t border-line px-4 py-3" role="status" aria-live="polite">
        {icon && <icon.Icon size={32} strokeWidth={2} aria-hidden="true" className={`shrink-0 ${icon.className}`} />}
        <div className="min-w-0 flex-1">
          <p className="font-semibold">{title}</p>
          {detail && <p className="text-sm text-fg-muted">{detail}</p>}
          {view.phase === 'challenge' && view.current && (
            <p className="text-sm text-fg-muted">
              {t.face.challengeStep} <Num value={view.step} /> / <Num value={view.total} /> ·{' '}
              <Num value={view.secondsLeft} options={oneDecimal} /> {t.face.secondsLeft}
            </p>
          )}
          {(view.phase === 'challenge' || view.phase === 'capturing') && !view.faceFound && (
            <p className="text-sm text-warning">{t.presence.noFace}</p>
          )}
        </div>
      </div>
    </div>
  )
}
