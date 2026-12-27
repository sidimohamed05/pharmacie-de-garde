import { useState } from 'react'
import { Download } from 'lucide-react'
import { Alert, Button } from '../components/Form'
import { useI18n } from '../i18n/context'
import { proErrorMessage } from './errors'

/** Builds and downloads a file, with its progress and its error. */
export function ExcelButton({ label, run }: { label: string; run: () => Promise<void> }) {
  const { t } = useI18n()
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<string | null>(null)
  const click = async () => {
    setBusy(true)
    setError(null)
    try {
      await run()
    } catch (e) {
      setError(proErrorMessage(e, t))
    } finally {
      setBusy(false)
    }
  }
  return (
    <div className="flex flex-col items-end gap-1">
      <Button type="button" variant="secondary" loading={busy} loadingLabel={t.group.exporting} onClick={() => void click()}>
        <Download size={18} aria-hidden="true" />
        {label}
      </Button>
      {error && <Alert kind="error">{error}</Alert>}
    </div>
  )
}
