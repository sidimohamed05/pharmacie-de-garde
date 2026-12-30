import { LoaderCircle, ScanBarcode } from 'lucide-react'
import { lazy, Suspense, useState } from 'react'
import { Alert } from '../components/Form'
import { BottomSheet } from '../components/ui/BottomSheet'
import { isResolved, identifyBarcode, type BarcodeMedicine, type BarcodeResolution } from '../data'
import { useI18n } from '../i18n/context'
import { parseScan } from '../sell/gs1'
import { scanFeedback, unlockFeedback } from '../sell/scan'
import { proErrorMessage } from './errors'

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
 * Stock: scan a box → its row in the stock (shared dictionary, 045). Finding only: a code nobody knows adds
 * nothing here, goods are received through « إدخال بضاعة ».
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
  onFound: (medicine: BarcodeMedicine) => void
}) {
  return (
    <BottomSheet open={open} onClose={onClose} title="">
      {open && <Body pharmacyId={pharmacyId} onFound={onFound} />}
    </BottomSheet>
  )
}

function Body({ pharmacyId, onFound }: { pharmacyId: string; onFound: (medicine: BarcodeMedicine) => void }) {
  const { t } = useI18n()
  const tb = t.barcodes
  const [looking, setLooking] = useState(false)
  const [error, setError] = useState<string | null>(null)
  const [unknown, setUnknown] = useState(false)

  const onScan = async (text: string) => {
    scanFeedback()
    const { code } = parseScan(text)
    setError(null)
    setUnknown(false)
    if (!code) {
      setError(t.pro.errors.invalid_barcode)
      return
    }
    setLooking(true)
    try {
      const res: BarcodeResolution = await identifyBarcode(pharmacyId, code)
      if (isResolved(res)) onFound(res.medicine)
      else setUnknown(true)
    } catch (e) {
      setError(proErrorMessage(e, t))
    }
    setLooking(false)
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
      {unknown && <Alert kind="info">{tb.scanUnknown}</Alert>}
      {error && <Alert kind="error">{error}</Alert>}
    </div>
  )
}
