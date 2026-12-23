import { BrowserMultiFormatReader, type IScannerControls } from '@zxing/browser'
import { BarcodeFormat, DecodeHintType } from '@zxing/library'
import { useEffect, useRef, useState } from 'react'
import { GuideToggle } from '../components/GuideToggle'
import { useI18n } from '../i18n/context'
import { preloadGuide, say, stopGuide } from '../lib/guide'

/** No code read after this long: ask to come closer, then to hold steady, and so on. */
const ADVICE_AFTER_MS = 4000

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
  const { t, lang } = useI18n()
  const textsRef = useRef(t.guide)
  const langRef = useRef(lang)
  const [advice, setAdvice] = useState<'barcode_closer' | 'barcode_steady' | null>(null)
  const videoRef = useRef<HTMLVideoElement>(null)
  const onScanRef = useRef(onScan)
  const [error, setError] = useState(false)

  useEffect(() => {
    onScanRef.current = onScan
    textsRef.current = t.guide
    langRef.current = lang
  }, [onScan, t, lang])

  // Voice and text advice while nothing is read yet (files are fetched only now, when the camera opens).
  useEffect(() => {
    preloadGuide(langRef.current)
    let next: 'barcode_closer' | 'barcode_steady' = 'barcode_closer'
    const timer = setInterval(() => {
      setAdvice(next)
      void say(langRef.current, next, textsRef.current[next])
      next = next === 'barcode_closer' ? 'barcode_steady' : 'barcode_closer'
    }, ADVICE_AFTER_MS)
    return () => {
      clearInterval(timer)
      stopGuide()
    }
  }, [])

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
          setAdvice(null)
          void say(langRef.current, 'barcode_done', textsRef.current.barcode_done)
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
      <div className="flex items-center gap-2">
        <p className={`flex-1 ${advice ? 'text-base font-semibold text-navy' : 'text-sm text-slate'}`} role="status">
          {error ? t.sell.cameraError : advice ? t.guide[advice] : t.sell.aimHint}
        </p>
        <GuideToggle />
      </div>
    </div>
  )
}
