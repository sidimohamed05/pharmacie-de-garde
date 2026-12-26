import { CheckCheck, FileSpreadsheet, LoaderCircle } from 'lucide-react'
import { useId, useState } from 'react'
import { Alert, Button } from '../../components/Form'
import { Plural } from '../../components/Template'
import { importSupplierAccounts, type SupplierAccountResult, type SupplierAccountRow } from '../../data'
import { useI18n } from '../../i18n/context'
import { proErrorMessage } from '../errors'
import { ACCEPTED_FILES, extractTables } from '../import/extract'
import { ImportFileError } from '../import/types'
import { parseSupplierAccounts } from './supplierAccounts'

/** Read the file, show what each row would do, then apply. */
export function ImportAccounts({ pharmacyId, onDone }: { pharmacyId: string; onDone: () => void }) {
  const { t } = useI18n()
  const td = t.directory
  const tp = t.purchases
  const id = useId()
  const [preview, setPreview] = useState<{ rows: SupplierAccountRow[]; results: SupplierAccountResult[] } | null>(null)
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<string | null>(null)

  const read = async (file: File) => {
    setBusy(true)
    setError(null)
    setPreview(null)
    try {
      const rows = (await extractTables(file)).map(parseSupplierAccounts).find((r) => r && r.length > 0)
      if (!rows) setError(td.importNoColumns)
      else setPreview({ rows, results: await importSupplierAccounts(pharmacyId, rows, false) })
    } catch (e) {
      setError(e instanceof ImportFileError ? tp.importErrors[e.code] : proErrorMessage(e, t))
    }
    setBusy(false)
  }

  const apply = async () => {
    if (!preview) return
    setBusy(true)
    setError(null)
    try {
      await importSupplierAccounts(pharmacyId, preview.rows, true)
      onDone()
    } catch (e) {
      setError(proErrorMessage(e, t))
      setBusy(false)
    }
  }

  return (
    <div className="flex flex-col gap-3">
      <p className="text-sm text-slate">{td.importHint}</p>
      <label htmlFor={id} className="inline-flex min-h-12 cursor-pointer items-center justify-center gap-2 rounded-control border-2 border-dashed border-teal bg-white px-4 font-bold">
        <FileSpreadsheet size={20} aria-hidden="true" />
        {tp.chooseFile}
      </label>
      <input
        id={id}
        type="file"
        accept={`${ACCEPTED_FILES},.xls`}
        className="sr-only"
        onChange={(e) => {
          const file = e.target.files?.[0]
          e.target.value = ''
          if (file) void read(file)
        }}
      />
      {busy && (
        <p role="status" className="inline-flex items-center gap-2 text-slate">
          <LoaderCircle size={18} aria-hidden="true" className="motion-safe:animate-spin" />
          {t.common.loading}
        </p>
      )}
      {error && <Alert kind="error">{error}</Alert>}
      {preview && (
        <>
          <p className="font-bold">
            <Plural n={preview.results.length} forms={td.suppliersCount} />
          </p>
          <ul className="max-h-72 divide-y divide-edge overflow-y-auto rounded-control border border-edge bg-white">
            {preview.results.map((r, i) => (
              <li key={i} className="flex flex-col gap-0.5 p-2.5 text-sm">
                <span className="flex flex-wrap justify-between gap-2">
                  <bdi className="font-bold break-words">{r.supplier ?? r.name}</bdi>
                  <span className={r.match === 'invalid' ? 'font-semibold text-danger' : 'text-teal-dark'}>{td.matches[r.match]}</span>
                </span>
                <span className="text-slate">
                  {preview.rows[i].customer_no && (
                    <>
                      {tp.customerNo}: <bdi dir="ltr">{preview.rows[i].customer_no}</bdi>{' '}
                    </>
                  )}
                  {preview.rows[i].terms && tp.termsNames[preview.rows[i].terms as 'cash' | 'credit']}
                  {preview.rows[i].credit_days && (
                    <>
                      {' · '}
                      <Plural n={preview.rows[i].credit_days!} forms={tp.days} />
                    </>
                  )}
                </span>
              </li>
            ))}
          </ul>
          <Button type="button" loading={busy} onClick={() => void apply()}>
            <CheckCheck size={18} aria-hidden="true" />
            {td.apply}
          </Button>
        </>
      )}
    </div>
  )
}
