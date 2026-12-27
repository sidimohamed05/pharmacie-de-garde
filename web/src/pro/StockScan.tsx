import { LoaderCircle, ScanBarcode } from 'lucide-react'
import { lazy, Suspense, useState } from 'react'
import { Alert } from '../components/Form'
import { BottomSheet } from '../components/ui/BottomSheet'
import { isResolved, identifyBarcode, type BarcodeMedicine, type BarcodeResolution, type DisputedBarcode, type ReferenceBarcode, type SuggestedBarcode, type UnknownBarcode } from '../data'
import { useI18n } from '../i18n/context'
import { parseScan, type ScanInfo } from '../sell/gs1'
import { scanFeedback, unlockFeedback } from '../sell/scan'
import { BarcodeResolve } from './BarcodeResolve'
import { proErrorMessage } from './errors'
import { scanNote } from './boxScan'

const BarcodeScanner = lazy(() => import('../sell/BarcodeScanner').then((m) => ({ default: m.BarcodeScanner })))

/** The button of the stock page: « scan a box » (opens the sheet). */
export function StockScanButton({ onClick, disabled }: { onClick: () => void; disabled?: boolean }) {
  const { t } = useI18n()
  return (
    <button
      type="button"
      disabled={disabled}
      onClick={() => {
        unlockFeedback()
        onClick()
      }}
      className="inline-flex h-11 items-center gap-2 rounded-control border border-edge bg-white px-3 text-sm font-semibold text-navy hover:border-teal focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-teal disabled:cursor-not-allowed disabled:opacity-50"
    >
      <ScanBarcode size={18} aria-hidden="true" />
      {t.barcodes.scanBox}
    </button>
  )
}

/**
 * Stock: scan a box → the medicine opens through the shared dictionary (045); an unknown code asks « what is this
 * medicine? » once for every pharmacy. The expiry and the batch number read from a DataMatrix go along (`info`).
 */
export function StockScanSheet({
  pharmacyId,
  open,
  onClose,
  onFound,
}: {
  pharmacyId: string
  open: boolean
  onClose: () => void
  onFound: (medicine: BarcodeMedicine, info: ScanInfo) => void
}) {
  return (
    <BottomSheet open={open} onClose={onClose} title="">
      {open && <Body pharmacyId={pharmacyId} onFound={onFound} />}
    </BottomSheet>
  )
}

function Body({ pharmacyId, onFound }: { pharmacyId: string; onFound: (medicine: BarcodeMedicine, info: ScanInfo) => void }) {
  const { t } = useI18n()
  const tb = t.barcodes
  const [info, setInfo] = useState<ScanInfo | null>(null)
  const [pending, setPending] = useState<SuggestedBarcode | DisputedBarcode | ReferenceBarcode | UnknownBarcode | null>(null)
  const [looking, setLooking] = useState(false)
  const [error, setError] = useState<string | null>(null)

  const onScan = async (text: string) => {
    scanFeedback()
    const parsed = parseScan(text)
    setInfo(parsed)
    setError(null)
    if (!parsed.code) {
      setError(t.pro.errors.invalid_barcode)
      return
    }
    setLooking(true)
    try {
      const res: BarcodeResolution = await identifyBarcode(pharmacyId, parsed.code)
      if (isResolved(res)) onFound(res.medicine, parsed)
      else setPending(res)
    } catch (e) {
      setError(proErrorMessage(e, t))
    }
    setLooking(false)
  }

  if (pending && info) {
    return <BarcodeResolve key={pending.code} pharmacyId={pharmacyId} resolution={pending} onResolved={(m) => onFound(m, info)} />
  }
  return (
    <div className="flex flex-col gap-3">
      {looking ? (
        <p role="status" className="inline-flex items-center gap-2 py-6 text-sm text-slate">
          <LoaderCircle size={18} aria-hidden="true" className="motion-safe:animate-spin" />
          {tb.checking}
        </p>
      ) : (
        <Suspense fallback={<div className="aspect-[4/3] rounded-card bg-navy" />}>
          <BarcodeScanner onScan={(text) => void onScan(text)} />
        </Suspense>
      )}
      {info && scanNote(t, info) && <Alert kind="info">{scanNote(t, info)}</Alert>}
      {error && <Alert kind="error">{error}</Alert>}
    </div>
  )
}
