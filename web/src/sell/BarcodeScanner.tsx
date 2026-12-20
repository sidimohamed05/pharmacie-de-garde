import { BrowserMultiFormatReader, type IScannerControls } from '@zxing/browser'
import { BarcodeFormat, DecodeHintType } from '@zxing/library'
import { useEffect, useRef, useState } from 'react'
import { useI18n } from '../i18n/context'

// Formats found on medicine boxes: EAN/UPC under the bars, GS1 DataMatrix, Code 128.
const HINTS = new Map<DecodeHintType, unknown>([
  [
    DecodeHintType.POSSIBLE_FORMATS,
    [
      BarcodeFormat.EAN_13,
      BarcodeFormat.EAN_8,
      BarcodeFormat.UPC_A,
      BarcodeFormat.UPC_E,
      BarcodeFormat.CODE_128,
      BarcodeFormat.DATA_MATRIX,
    ],
  ],
])

/** Live camera scanner (back camera on phones). Calls onScan once, then stops. */
export function BarcodeScanner({ onScan }: { onScan: (text: string) => void }) {
  const { t } = useI18n()
  const videoRef = useRef<HTMLVideoElement>(null)
  const onScanRef = useRef(onScan)
  const [error, setError] = useState(false)

  useEffect(() => {
    onScanRef.current = onScan
  }, [onScan])

  useEffect(() => {
    const video = videoRef.current
    if (!video) return
    let done = false
    let controls: IScannerControls | null = null
    const reader = new BrowserMultiFormatReader(HINTS, { delayBetweenScanAttempts: 120 })
    reader
      .decodeFromConstraints(
        { video: { facingMode: { ideal: 'environment' }, width: { ideal: 1280 } }, audio: false },
        video,
        (result, _error, c) => {
          if (!result || done) return
          done = true
          c.stop()
          onScanRef.current(result.getText())
        },
      )
      .then((c) => {
        controls = c
        if (done) c.stop()
      })
      .catch((e: unknown) => {
        console.error('[scan] camera', e)
        if (!done) setError(true)
      })
    return () => {
      done = true
      controls?.stop()
    }
  }, [])

  return (
    <div className="flex flex-col gap-2">
      <div className="relative aspect-[4/3] overflow-hidden rounded-card border border-edge bg-navy">
        <video ref={videoRef} playsInline muted className="absolute inset-0 h-full w-full object-cover" />
        {/* Aiming frame: thin lines, no shadow. */}
        <div aria-hidden="true" className="pointer-events-none absolute inset-x-[12%] top-1/2 h-1/3 -translate-y-1/2 rounded-control border-2 border-teal" />
      </div>
      <p className="text-sm text-slate" role="status">
        {error ? t.sell.cameraError : t.sell.aimHint}
      </p>
    </div>
  )
}
