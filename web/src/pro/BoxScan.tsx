import { BadgeCheck, Link2, ScanBarcode, TriangleAlert, X } from 'lucide-react'
import { lazy, Suspense, useState } from 'react'
import { Alert, Button } from '../components/Form'
import { isResolved, identifyBarcode, setBarcodeLink, type BarcodeResolution } from '../data'
import { useI18n } from '../i18n/context'
import { parseScan, type ScanInfo } from '../sell/gs1'
import { scanFeedback, unlockFeedback } from '../sell/scan'
import { proErrorMessage } from './errors'
import { scanNote } from './boxScan'

// The camera library loads only when the scanner opens.
const BarcodeScanner = lazy(() => import('../sell/BarcodeScanner').then((m) => ({ default: m.BarcodeScanner })))

/**
 * « Scan the box » while receiving a batch of a KNOWN medicine: reads the barcode or the DataMatrix, hands the expiry
 * and the batch number to the form (still editable), and checks the code against the dictionary (045):
 *  - the code belongs to another medicine → a warning, nothing is changed;
 *  - the code is unknown / only suggested → « link this code to this medicine » (shared with every pharmacy).
 */
export function BoxScan({
  pharmacyId,
  medicineId,
  onInfo,
}: {
  pharmacyId: string
  medicineId: string
  onInfo: (info: ScanInfo) => void
}) {
  const { t } = useI18n()
  const tb = t.barcodes
  const [scanning, setScanning] = useState(false)
  const [info, setInfo] = useState<ScanInfo | null>(null)
  const [resolution, setResolution] = useState<BarcodeResolution | null>(null)
  const [busy, setBusy] = useState(false)
  const [linked, setLinked] = useState(false)
  const [error, setError] = useState<string | null>(null)

  const onScan = async (text: string) => {
    scanFeedback()
    setScanning(false)
    const parsed = parseScan(text)
    setInfo(parsed)
    setLinked(false)
    setError(null)
    onInfo(parsed)
    if (!parsed.code) return
    try {
      setResolution(await identifyBarcode(pharmacyId, parsed.code))
    } catch (e) {
      setResolution(null)
      setError(proErrorMessage(e, t))
    }
  }

  const link = async () => {
    if (!info?.code) return
    setBusy(true)
    setError(null)
    try {
      await setBarcodeLink(pharmacyId, info.code, medicineId)
      setLinked(true)
    } catch (e) {
      setError(proErrorMessage(e, t))
    }
    setBusy(false)
  }

  const note = info ? scanNote(t, info) : null
  const other = resolution && isResolved(resolution) && resolution.medicine.id !== medicineId ? resolution.medicine : null
  const same = resolution && isResolved(resolution) && resolution.medicine.id === medicineId
  const canLink = info?.code && resolution && !linked && !same && !other

  return (
    <div className="flex flex-col gap-2">
      <div className="flex flex-wrap items-center gap-2">
        <button
          type="button"
          aria-expanded={scanning}
          onClick={() => {
            unlockFeedback()
            setScanning((s) => !s)
          }}
          className="inline-flex h-11 items-center gap-2 rounded-control bg-navy px-3 text-sm font-semibold text-white hover:bg-navy/90 focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-teal"
        >
          {scanning ? <X size={18} aria-hidden="true" /> : <ScanBarcode size={18} aria-hidden="true" />}
          {scanning ? t.pro.stock.stopScan : tb.scanBox}
        </button>
        <span className="text-xs text-slate">{tb.scanBoxHint}</span>
      </div>
      {scanning && (
        <Suspense fallback={<div className="aspect-[4/3] rounded-card bg-navy" />}>
          <BarcodeScanner onScan={(text) => void onScan(text)} />
        </Suspense>
      )}
      {note && <Alert kind="info">{note}</Alert>}
      {other && (
        <Alert kind="error">
          <span className="inline-flex items-start gap-2">
            <TriangleAlert size={16} aria-hidden="true" className="mt-0.5 shrink-0" />
            {tb.otherMedicine.replace('{name}', other.name)}
          </span>
        </Alert>
      )}
      {linked && (
        <Alert kind="success">
          <span className="inline-flex items-center gap-2">
            <BadgeCheck size={16} aria-hidden="true" />
            {tb.linkedHere}
          </span>
        </Alert>
      )}
      {canLink && (
        <div className="flex flex-col items-start gap-1">
          <p className="text-sm text-slate">{tb.unknownCode}</p>
          <Button type="button" variant="secondary" loading={busy} loadingLabel={tb.saving} onClick={() => void link()}>
            <Link2 size={18} aria-hidden="true" />
            {tb.linkHere}
          </Button>
        </div>
      )}
      {error && <Alert kind="error">{error}</Alert>}
    </div>
  )
}
