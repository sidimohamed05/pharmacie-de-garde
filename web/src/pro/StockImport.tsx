import { CircleCheck, CircleX, Download, FileUp, Plus } from 'lucide-react'
import { useId, useMemo, useRef, useState, type ChangeEvent } from 'react'
import { Alert, Button } from '../components/Form'
import { Ltr, Num } from '../components/Numbers'
import { Plural, Template } from '../components/Template'
import { useI18n } from '../i18n/context'
import { bulkImportStock, DataError } from '../data'
import { proErrorMessage } from './errors'
import {
  buildPreview,
  ImportFileError,
  MAX_IMPORT_ROWS,
  readSpreadsheet,
  toParsedRows,
  type CatalogMedicine,
  type ImportFileErrorCode,
  type ImportMode,
  type ParsedRow,
  type PreviewRow,
} from './import/parse'
import { buildTemplate, downloadBlob } from './import/template'

/** Example rows of the template: two medicines of the initial catalog (003). */
const TEMPLATE_EXAMPLES: [string, string, string, string, number][] = [
  ['Doliprane', 'Paracétamol', 'Comprimé 500 mg', '', 40],
  ['Augmentin', 'Amoxicilline + acide clavulanique', 'Comprimé 1 g/125 mg', '', 12],
]

type Loaded = { fileName: string; rows: ParsedRow[] }
type Done = { imported: number; errors: number }

const chipClass = (active: boolean) =>
  `inline-flex h-9 items-center gap-2 rounded-md border px-3 text-sm font-medium ${
    active ? 'border-accent bg-accent-soft text-fg' : 'border-line bg-surface text-fg-muted hover:border-accent'
  }`

function RowStatus({ row }: { row: PreviewRow }) {
  const { t } = useI18n()
  const ti = t.pro.import
  if (row.status === 'error') {
    return (
      <span className="flex flex-col gap-0.5 text-closed">
        <span className="inline-flex items-center gap-1 font-medium">
          <CircleX size={16} aria-hidden="true" className="shrink-0" />
          {ti.statusError}
        </span>
        <span className="text-xs text-fg">
          {row.error === 'duplicate' ? (
            <Template text={ti.errors.duplicate} values={{ line: <Num value={row.duplicateOf ?? 0} /> }} />
          ) : (
            ti.errors[row.error]
          )}
        </span>
      </span>
    )
  }
  if (row.status === 'new') {
    return (
      <span className="inline-flex items-center gap-1 font-medium">
        <Plus size={16} aria-hidden="true" className="shrink-0 text-fg-muted" />
        {ti.statusNew}
      </span>
    )
  }
  return (
    <span className="flex flex-col gap-0.5">
      <span className="inline-flex items-center gap-1 font-medium text-open">
        <CircleCheck size={16} aria-hidden="true" className="shrink-0" />
        {ti.statusCatalog}
      </span>
      {row.linksBarcode && <span className="text-xs text-fg-muted">{ti.linksBarcode}</span>}
    </span>
  )
}

function RowQuantity({ row, mode }: { row: PreviewRow; mode: ImportMode }) {
  const { t } = useI18n()
  const ti = t.pro.import
  if (row.status === 'error') {
    return row.quantityText ? <Ltr className="text-fg-muted">{row.quantityText}</Ltr> : null
  }
  return (
    <span className="flex flex-col">
      <span className="font-semibold tabular-nums">
        <Num value={row.result} />
      </span>
      {row.current !== null && (
        <span className="text-xs text-fg-muted tabular-nums">
          {mode === 'add' ? (
            <Ltr>
              <Template text={ti.addedQty} values={{ current: <Num value={row.current} />, added: <Num value={row.quantity ?? 0} /> }} />
            </Ltr>
          ) : (
            <Template text={ti.currentQty} values={{ n: <Num value={row.current} /> }} />
          )}
        </span>
      )}
    </span>
  )
}

/** Owner: import a whole stock list from .xlsx / .csv, with a preview before saving. */
export function StockImport({
  pharmacyId,
  catalog,
  stock,
  onImported,
}: {
  pharmacyId: string
  catalog: CatalogMedicine[]
  /** Current quantities by medicine id. */
  stock: Map<string, number>
  onImported: () => Promise<void>
}) {
  const { t } = useI18n()
  const ti = t.pro.import
  const inputId = useId()
  const inputRef = useRef<HTMLInputElement>(null)
  const [loaded, setLoaded] = useState<Loaded | null>(null)
  const [reading, setReading] = useState(false)
  const [fileError, setFileError] = useState<ImportFileErrorCode | null>(null)
  const [mode, setMode] = useState<ImportMode>('replace')
  const [onlyErrors, setOnlyErrors] = useState(false)
  const [saving, setSaving] = useState(false)
  const [saveError, setSaveError] = useState<{ message: string; line?: number } | null>(null)
  const [done, setDone] = useState<Done | null>(null)
  const [templateBusy, setTemplateBusy] = useState(false)

  const preview = useMemo(
    () => (loaded ? buildPreview(loaded.rows, catalog, stock, mode) : []),
    [loaded, catalog, stock, mode],
  )
  const counts = useMemo(
    () => ({
      catalog: preview.filter((r) => r.status === 'catalog').length,
      new: preview.filter((r) => r.status === 'new').length,
      error: preview.filter((r) => r.status === 'error').length,
    }),
    [preview],
  )
  const valid = counts.catalog + counts.new
  const shown = onlyErrors ? preview.filter((r) => r.status === 'error') : preview

  const downloadTemplate = async () => {
    setTemplateBusy(true)
    try {
      const blob = await buildTemplate({
        sheetName: ti.sheetName,
        headers: ti.headers,
        examples: TEMPLATE_EXAMPLES,
        rightToLeft: document.documentElement.dir === 'rtl',
      })
      downloadBlob(blob, 'dawai-stock.xlsx')
    } finally {
      setTemplateBusy(false)
    }
  }

  const reset = () => {
    setLoaded(null)
    setFileError(null)
    setSaveError(null)
    setOnlyErrors(false)
    if (inputRef.current) inputRef.current.value = ''
  }

  const onFile = async (event: ChangeEvent<HTMLInputElement>) => {
    const file = event.target.files?.[0]
    if (!file) return
    reset()
    setDone(null)
    setReading(true)
    try {
      const rows = toParsedRows(await readSpreadsheet(file))
      setLoaded({ fileName: file.name, rows })
    } catch (e) {
      if (!(e instanceof ImportFileError)) console.error('[import]', e)
      setFileError(e instanceof ImportFileError ? e.code : 'unreadable')
    } finally {
      setReading(false)
      // The same file can be chosen again after fixing it.
      if (inputRef.current) inputRef.current.value = ''
    }
  }

  const save = async () => {
    const rows = preview.filter((r) => r.status !== 'error')
    if (rows.length === 0) return
    setSaving(true)
    setSaveError(null)
    let imported: number
    try {
      imported = (
        await bulkImportStock(
          pharmacyId,
          mode,
          rows.map((r) => ({ name: r.name, dci: r.dci, form: r.form, barcode: r.barcode, quantity: r.quantity })),
        )
      ).imported
    } catch (error) {
      setSaving(false)
      const message = proErrorMessage(error, t)
      // The server names the failing row ("row 3" = 3rd row sent) → line in the file.
      const details = error instanceof DataError ? error.details : null
      const index = Number((details ?? '').match(/^row (\d+)$/)?.[1])
      const line = rows[index - 1]?.line
      setSaveError({ message, line })
      return
    }
    await onImported()
    setSaving(false)
    setDone({ imported, errors: counts.error })
    reset()
  }

  const fileErrorText = (code: ImportFileErrorCode) =>
    code === 'tooMany' ? <Template text={ti.fileErrors.tooMany} values={{ max: <Num value={MAX_IMPORT_ROWS} /> }} /> : ti.fileErrors[code]

  return (
    <section className="flex flex-col gap-3 rounded-lg border border-line bg-surface p-4">
      <h2 className="text-sm font-semibold text-fg-muted">{ti.title}</h2>
      <p className="text-sm text-fg-muted">{ti.intro}</p>

      <div className="flex flex-wrap gap-2">
        <Button type="button" variant="secondary" loading={templateBusy} onClick={() => void downloadTemplate()}>
          <Download size={18} aria-hidden="true" />
          {ti.downloadTemplate}
        </Button>
        <input
          ref={inputRef}
          id={inputId}
          type="file"
          accept=".xlsx,.csv,text/csv,application/vnd.openxmlformats-officedocument.spreadsheetml.sheet"
          className="peer sr-only"
          onChange={(e) => void onFile(e)}
          disabled={reading || saving}
        />
        <label
          htmlFor={inputId}
          className="inline-flex h-11 cursor-pointer items-center justify-center gap-2 rounded-md border border-line bg-surface px-4 font-medium text-fg hover:border-accent hover:bg-accent-soft peer-focus-visible:outline-2 peer-focus-visible:outline-primary peer-disabled:cursor-not-allowed peer-disabled:opacity-60"
        >
          <FileUp size={18} aria-hidden="true" />
          {loaded ? ti.changeFile : ti.chooseFile}
        </label>
      </div>

      {reading && <p className="text-sm text-fg-muted">{ti.reading}</p>}
      {fileError && <Alert kind="error">{fileErrorText(fileError)}</Alert>}
      {done && (
        <Alert kind="success">
          {done.errors > 0 ? (
            <Template
              text={ti.doneWithErrors}
              values={{ medicines: <Plural n={done.imported} forms={ti.medicines} />, errors: <Plural n={done.errors} forms={ti.errorLines} /> }}
            />
          ) : (
            <Template text={ti.done} values={{ medicines: <Plural n={done.imported} forms={ti.medicines} /> }} />
          )}
        </Alert>
      )}

      {loaded && (
        <div className="flex flex-col gap-3 border-t border-line pt-3">
          <div className="flex flex-wrap items-baseline justify-between gap-2">
            <h3 className="font-semibold">{ti.previewTitle}</h3>
            <bdi dir="ltr" className="max-w-full truncate text-sm text-fg-muted">
              {loaded.fileName}
            </bdi>
          </div>

          <dl className="flex flex-wrap gap-x-5 gap-y-1 text-sm">
            <div className="flex items-center gap-1">
              <CircleCheck size={16} aria-hidden="true" className="text-open" />
              <dt className="text-fg-muted">{ti.inCatalogCount}</dt>
              <dd className="font-semibold tabular-nums">
                <Num value={counts.catalog} />
              </dd>
            </div>
            <div className="flex items-center gap-1">
              <Plus size={16} aria-hidden="true" className="text-fg-muted" />
              <dt className="text-fg-muted">{ti.newCount}</dt>
              <dd className="font-semibold tabular-nums">
                <Num value={counts.new} />
              </dd>
            </div>
            <div className="flex items-center gap-1">
              <CircleX size={16} aria-hidden="true" className={counts.error > 0 ? 'text-closed' : 'text-fg-muted'} />
              <dt className="text-fg-muted">{ti.errorCount}</dt>
              <dd className="font-semibold tabular-nums">
                <Num value={counts.error} />
              </dd>
            </div>
          </dl>

          <fieldset className="flex flex-col gap-2">
            <legend className="mb-2 text-sm font-medium">{ti.modeLabel}</legend>
            {(['replace', 'add'] as const).map((m) => (
              <label
                key={m}
                className={`flex cursor-pointer items-start gap-3 rounded-md border p-3 ${
                  mode === m ? 'border-accent bg-accent-soft' : 'border-line hover:border-accent'
                }`}
              >
                <input
                  type="radio"
                  name={`${inputId}-mode`}
                  value={m}
                  checked={mode === m}
                  onChange={() => setMode(m)}
                  className="mt-1 accent-primary"
                />
                <span className="flex flex-col">
                  <span className="font-medium">{m === 'replace' ? ti.modeReplace : ti.modeAdd}</span>
                  <span className="text-sm text-fg-muted">{m === 'replace' ? ti.modeReplaceHint : ti.modeAddHint}</span>
                </span>
              </label>
            ))}
          </fieldset>

          {counts.error > 0 && (
            <div role="group" aria-label={ti.previewTitle} className="flex flex-wrap gap-2">
              <button type="button" aria-pressed={!onlyErrors} className={chipClass(!onlyErrors)} onClick={() => setOnlyErrors(false)}>
                {ti.showAll}
                <span className="tabular-nums">
                  <Num value={preview.length} />
                </span>
              </button>
              <button type="button" aria-pressed={onlyErrors} className={chipClass(onlyErrors)} onClick={() => setOnlyErrors(true)}>
                {ti.showErrors}
                <span className="tabular-nums">
                  <Num value={counts.error} />
                </span>
              </button>
            </div>
          )}

          <div className="max-h-[60dvh] overflow-auto rounded-md border border-line">
            <table className="w-full min-w-[34rem] border-collapse text-sm">
              <thead className="sticky top-0 bg-bg text-start text-xs text-fg-muted">
                <tr>
                  <th scope="col" className="w-14 px-3 py-2 text-start font-medium">{ti.colLine}</th>
                  <th scope="col" className="px-3 py-2 text-start font-medium">{ti.colMedicine}</th>
                  <th scope="col" className="w-28 px-3 py-2 text-start font-medium">{ti.colQuantity}</th>
                  <th scope="col" className="w-48 px-3 py-2 text-start font-medium">{ti.colStatus}</th>
                </tr>
              </thead>
              <tbody className="divide-y divide-line">
                {shown.map((row) => (
                  <tr key={row.line} className="align-top">
                    <td className="px-3 py-2 text-fg-muted tabular-nums">
                      <Num value={row.line} />
                    </td>
                    <td className="px-3 py-2">
                      <span className="flex min-w-0 flex-col">
                        <bdi dir="ltr" className="font-medium break-words">
                          {row.name || '—'}
                          {row.form && <span className="font-normal text-fg-muted"> · {row.form}</span>}
                        </bdi>
                        {row.dci && (
                          <bdi dir="ltr" className="text-xs break-words text-fg-muted">
                            {row.dci}
                          </bdi>
                        )}
                        {row.barcode && <Ltr className="text-xs text-fg-muted tabular-nums">{row.barcode}</Ltr>}
                      </span>
                    </td>
                    <td className="px-3 py-2">
                      <RowQuantity row={row} mode={mode} />
                    </td>
                    <td className="px-3 py-2">
                      <RowStatus row={row} />
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>

          {counts.error > 0 && <p className="text-sm text-fg-muted">{ti.errorsSkipped}</p>}
          {saveError && (
            <Alert kind="error">
              {saveError.line ? (
                <Template text={ti.serverRowError} values={{ line: <Num value={saveError.line} />, message: saveError.message }} />
              ) : (
                saveError.message
              )}
            </Alert>
          )}

          <div className="flex flex-wrap gap-2">
            <Button type="button" loading={saving} loadingLabel={ti.importing} disabled={valid === 0} onClick={() => void save()}>
              <FileUp size={18} aria-hidden="true" />
              <Template text={ti.importButton} values={{ medicines: <Plural n={valid} forms={ti.medicines} /> }} />
            </Button>
            <Button type="button" variant="secondary" disabled={saving} onClick={reset}>
              {ti.cancel}
            </Button>
          </div>
        </div>
      )}
    </section>
  )
}
