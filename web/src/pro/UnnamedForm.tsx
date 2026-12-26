import { Check, ScanBarcode } from 'lucide-react'
import { lazy, Suspense, useState, type FormEvent } from 'react'
import { Alert } from '../components/Form'
import { BottomSheet } from '../components/ui/BottomSheet'
import { isResolved, linkBarcode, nameItem, identifyBarcode } from '../data'
import { useI18n } from '../i18n/context'
import { parseScan } from '../sell/gs1'
import { scanFeedback, unlockFeedback } from '../sell/scan'
import { proErrorMessage } from './errors'

const BarcodeScanner = lazy(() => import('../sell/BarcodeScanner').then((m) => ({ default: m.BarcodeScanner })))

const buttonClass =
  'inline-flex h-10 shrink-0 items-center justify-center gap-1.5 rounded-control border border-edge bg-white px-3 text-sm font-semibold text-navy hover:border-teal hover:bg-teal-soft focus-visible:outline-2 focus-visible:outline-teal disabled:opacity-50'

/**
 * Quick naming of an item without a name (051), one row at a time: type and press Enter (the next row takes the focus),
 * or scan the box: a known barcode gives the name; an unknown one is linked to the item when the name is saved.
 */
export function UnnamedForm({
  pharmacyId,
  medicineId,
  label,
  onNamed,
}: {
  pharmacyId: string
  medicineId: string
  /** « صنف بلا اسم — code » */
  label: string
  onNamed: (name: string) => void
}) {
  const { t } = useI18n()
  const [name, setName] = useState('')
  const [unknownCode, setUnknownCode] = useState<string | null>(null)
  const [scanning, setScanning] = useState(false)
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<string | null>(null)

  const onScan = async (text: string) => {
    scanFeedback()
    setScanning(false)
    setError(null)
    setUnknownCode(null)
    const { code } = parseScan(text)
    if (!code) {
      setError(t.pro.errors.invalid_barcode)
      return
    }
    try {
      const found = await identifyBarcode(pharmacyId, code)
      if (isResolved(found) && found.medicine.id !== medicineId) setName([found.medicine.name, found.medicine.form].filter(Boolean).join(' '))
      else {
        // Named by the BDPM or Open Beauty Facts: proposed in the field, saved only when the pharmacist says so.
        if (found.state === 'reference') setName([found.name, found.form].filter(Boolean).join(' ').slice(0, 200))
        setUnknownCode(code)
      }
    } catch (e) {
      setError(proErrorMessage(e, t))
    }
  }

  const submit = async (event: FormEvent<HTMLFormElement>) => {
    event.preventDefault()
    if (name.trim().length < 2 || busy) return
    const next = event.currentTarget.closest('li')?.nextElementSibling?.querySelector<HTMLInputElement>('input[data-unnamed]')
    setBusy(true)
    setError(null)
    try {
      const kept = await nameItem(pharmacyId, medicineId, name.trim())
      // Best effort: the name is saved even if the code cannot be linked.
      if (unknownCode) await linkBarcode(pharmacyId, medicineId, unknownCode).catch(() => undefined)
      next?.focus()
      onNamed(kept)
    } catch (e) {
      setError(proErrorMessage(e, t, { invalid_name: 'invalid_item_name' }))
      setBusy(false)
    }
  }

  return (
    <form onSubmit={(e) => void submit(e)} className="mt-1 flex w-full flex-col gap-1.5">
      <div className="flex flex-wrap gap-2">
        <input
          data-unnamed
          dir="auto"
          autoComplete="off"
          maxLength={200}
          enterKeyHint="next"
          aria-label={t.pro.stock.nameField.replace('{name}', label)}
          placeholder={t.pro.stock.namePlaceholder}
          value={name}
          onChange={(e) => setName(e.target.value)}
          className="h-10 min-w-44 flex-1 rounded-control border border-edge bg-white px-3 placeholder:text-slate focus-visible:border-navy focus-visible:outline-2 focus-visible:outline-offset-0 focus-visible:outline-navy"
        />
        <button type="submit" className={buttonClass} disabled={busy || name.trim().length < 2}>
          <Check size={16} aria-hidden="true" />
          {t.pro.stock.saveName}
        </button>
        <button
          type="button"
          className={buttonClass}
          onClick={() => {
            unlockFeedback()
            setScanning(true)
          }}
        >
          <ScanBarcode size={16} aria-hidden="true" />
          {t.pro.stock.scanName}
        </button>
      </div>
      {unknownCode && <Alert kind="info">{t.pro.stock.scanNameUnknown}</Alert>}
      {error && <Alert kind="error">{error}</Alert>}
      <BottomSheet open={scanning} onClose={() => setScanning(false)} title={t.pro.stock.scanName}>
        {scanning && (
          <Suspense fallback={<div className="aspect-[4/3] rounded-card bg-navy" />}>
            <BarcodeScanner onScan={(text) => void onScan(text)} />
          </Suspense>
        )}
      </BottomSheet>
    </form>
  )
}
