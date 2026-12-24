import { lazy, Suspense, useId, useState } from 'react'
import { ScanBarcode, X } from 'lucide-react'
import { useI18n } from '../i18n/context'
import { parseScan, type ScanInfo } from '../sell/gs1'
import { normalizeBarcode, scanFeedback, unlockFeedback } from '../sell/scan'

// The camera library (zxing) loads only when the scanner opens (same scanner as the sale screen).
const BarcodeScanner = lazy(() => import('../sell/BarcodeScanner').then((m) => ({ default: m.BarcodeScanner })))

const inputClass =
  'h-11 w-full min-w-0 rounded-control border border-edge bg-white px-3 text-navy placeholder:text-slate focus-visible:border-navy focus-visible:outline-2 focus-visible:outline-offset-0 focus-visible:outline-navy'

/**
 * Barcode of a box: typed by hand, or « Scan with the camera » (the scanner opens right below,
 * fills the field and closes). Spaces are removed by the server.
 */
export function BarcodeInput({
  value,
  onChange,
  hint,
  label,
  autoFocus,
  onScanned,
}: {
  value: string
  onChange: (value: string) => void
  hint?: string
  label?: string
  autoFocus?: boolean
  /** After a camera scan: what the box said (expiry and batch number of a DataMatrix), to prefill the form. */
  onScanned?: (info: ScanInfo) => void
}) {
  const { t } = useI18n()
  const id = useId()
  const [scanning, setScanning] = useState(false)

  return (
    <div className="flex flex-col gap-1.5">
      <label htmlFor={id} className="text-sm font-medium">
        {label ?? t.pro.stock.barcode}
      </label>
      <div className="flex gap-2">
        <input
          id={id}
          dir="ltr"
          inputMode="numeric"
          autoComplete="off"
          autoFocus={autoFocus}
          className={inputClass}
          value={value}
          onChange={(e) => onChange(e.target.value)}
        />
        <button
          type="button"
          aria-expanded={scanning}
          onClick={() => {
            unlockFeedback()
            setScanning((s) => !s)
          }}
          className="inline-flex h-11 shrink-0 items-center gap-2 rounded-control bg-navy px-3 text-sm font-semibold text-white hover:bg-navy/90 focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-teal"
        >
          {scanning ? <X size={18} aria-hidden="true" /> : <ScanBarcode size={18} aria-hidden="true" />}
          {scanning ? t.pro.stock.stopScan : t.pro.stock.scanWithCamera}
        </button>
      </div>
      {scanning && (
        // Mounted only while open: the camera stops when it closes.
        <Suspense fallback={<div className="aspect-[4/3] rounded-card bg-navy" />}>
          <BarcodeScanner
            onScan={(text) => {
              scanFeedback()
              onChange(normalizeBarcode(text))
              onScanned?.(parseScan(text))
              setScanning(false)
            }}
          />
        </Suspense>
      )}
      {hint && <p className="text-xs text-slate">{hint}</p>}
    </div>
  )
}
