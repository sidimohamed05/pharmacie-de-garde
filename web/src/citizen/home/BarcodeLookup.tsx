import { lazy, Suspense, useState } from 'react'
import { LoaderCircle, ScanBarcode, Search } from 'lucide-react'
import { Button } from '../../components/ui/Button'
import { findMedicineByBarcode, type Medicine } from '../../data'
import { useI18n } from '../../i18n/context'
import { isValidBarcode, normalizeBarcode, scanFeedback } from '../../sell/scan'
import { Form } from '../../components/Form'
import { HomeSearch } from './HomeSearch'

// The camera library (zxing) loads only when the scanner opens.
const BarcodeScanner = lazy(() => import('../../sell/BarcodeScanner').then((m) => ({ default: m.BarcodeScanner })))

type State = { step: 'scan' } | { step: 'looking' } | { step: 'notFound' } | { step: 'invalid' } | { step: 'error' }

/** Camera scan or typed number → catalog medicine. Content of a bottom sheet. */
export function BarcodeLookup({ onFound }: { onFound: (medicine: Medicine) => void }) {
  const { t } = useI18n()
  const [state, setState] = useState<State>({ step: 'scan' })
  const [typed, setTyped] = useState('')
  const [attempt, setAttempt] = useState(0)

  const lookup = async (raw: string, scanned: boolean) => {
    const code = normalizeBarcode(raw)
    if (!isValidBarcode(code)) {
      setState({ step: 'invalid' })
      return
    }
    if (scanned) scanFeedback()
    setState({ step: 'looking' })
    try {
      const medicine = await findMedicineByBarcode(code)
      if (medicine) onFound(medicine)
      else setState({ step: 'notFound' })
    } catch {
      setState({ step: 'error' })
    }
  }

  const message =
    state.step === 'notFound' ? t.home.notFound : state.step === 'invalid' ? t.home.invalidCode : state.step === 'error' ? t.home.lookupError : null

  return (
    <div className="flex flex-col gap-4">
      {state.step === 'scan' ? (
        <Suspense fallback={<div className="aspect-[4/3] rounded-card bg-navy-deep" />}>
          <BarcodeScanner key={attempt} onScan={(text) => void lookup(text, true)} />
        </Suspense>
      ) : state.step === 'looking' ? (
        <p role="status" className="inline-flex items-center gap-2 py-6 text-sm text-slate">
          <LoaderCircle size={18} className="animate-spin" aria-hidden="true" />
          {t.home.searching}
        </p>
      ) : (
        <div className="flex flex-col items-start gap-3">
          <p role="alert" className="rounded-2xl bg-warn-soft px-4 py-3 text-sm font-medium text-warn-ink">
            {message}
          </p>
          {state.step === 'notFound' && (
            // Unknown barcode: the name search right here, so the sheet is not a dead end.
            <div className="w-full">
              <HomeSearch onSelect={onFound} label={t.home.searchByName} />
            </div>
          )}
          <Button
            variant="soft"
            icon={ScanBarcode}
            onClick={() => {
              setAttempt((n) => n + 1)
              setState({ step: 'scan' })
            }}
          >
            {t.home.scanAgain}
          </Button>
        </div>
      )}

      <Form
        className="flex flex-col gap-2"
        onSubmit={(e) => {
          e.preventDefault()
          if (typed.trim()) void lookup(typed, false)
        }}
      >
        <label htmlFor="barcode-typed" className="text-sm font-semibold">
          {t.home.manualLabel}
        </label>
        <div className="flex gap-2">
          <input
            id="barcode-typed"
            dir="ltr"
            inputMode="numeric"
            autoComplete="off"
            value={typed}
            onChange={(e) => setTyped(e.target.value)}
            placeholder="6111234567890"
            className="h-11 min-w-0 flex-1 rounded-control bg-mist px-3.5 font-medium tabular-nums outline-none placeholder:text-slate/70 focus-visible:outline-2 focus-visible:outline-teal"
          />
          <Button type="submit" variant="dark" icon={Search} disabled={!typed.trim() || state.step === 'looking'}>
            {t.home.find}
          </Button>
        </div>
      </Form>
    </div>
  )
}
