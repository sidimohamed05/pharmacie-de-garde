import { CircleCheck, Download, FileUp, LoaderCircle, RefreshCw, ShieldCheck } from 'lucide-react'
import { useRef, useState, type ChangeEvent } from 'react'
import { Link, Navigate } from 'react-router'
import { Alert, Button } from '../../components/Form'
import { Num } from '../../components/Numbers'
import { Template } from '../../components/Template'
import { getImportLayouts, getPharmacyCatalog, getStock, matchImportRows, saveImportLayout, type CatalogMedicine, isManagerRole } from '../../data'
import { useI18n } from '../../i18n/context'
import { proErrorMessage } from '../../pro/errors'
import { useMembership } from '../../pro/membership'
import { ProPage } from '../../pro/ProPage'
import { bestTable, signatureOf, type Analysis } from '../../pro/import/analyze'
import { ApplyStep } from '../../pro/import/ApplyStep'
import { ColumnsStep } from '../../pro/import/ColumnsStep'
import { ACCEPTED_FILES, extractTables } from '../../pro/import/extract'
import { LastImport } from '../../pro/import/LastImport'
import { toReviewRow, type ReviewRow } from '../../pro/import/review'
import { ReviewStep } from '../../pro/import/ReviewStep'
import { toFileRows } from '../../pro/import/rows'
import { buildTemplate, downloadBlob } from '../../pro/import/template'
import { ImportFileError, MAX_IMPORT_ROWS, type Columns, type ImportFileErrorCode, type Table } from '../../pro/import/types'

/** Example rows of the template: two medicines of the initial catalog (003), with a sale price (MRU). */
const TEMPLATE_EXAMPLES: [string, string, string, string, number, number][] = [
  ['Doliprane', 'Paracétamol', 'Comprimé 500 mg', '', 40, 60],
  ['Augmentin', 'Amoxicilline + acide clavulanique', 'Comprimé 1 g/125 mg', '', 12, 350],
]

type FileInfo = { name: string; tables: Table[]; best: number; layouts: Record<string, Columns> }
type Review = {
  rows: ReviewRow[]
  ignored: number
  catalog: CatalogMedicine[]
  stock: Map<string, number>
  stockIds: ReadonlySet<string>
  stockPrices: Map<string, number | null>
  official: Map<string, number | null>
}
type Step =
  | { kind: 'file' }
  | { kind: 'columns' }
  | { kind: 'matching'; done: number; total: number }
  | { kind: 'review' }
  | { kind: 'apply' }
  | { kind: 'done'; added: number; updated: number }

const STEP_INDEX: Record<Step['kind'], number> = { file: 0, columns: 1, matching: 2, review: 2, apply: 3, done: 3 }

function Steps({ current }: { current: number }) {
  const { t } = useI18n()
  return (
    <ol className="flex gap-2">
      {t.pro.import.steps.map((label, i) => (
        <li key={label} aria-current={i === current ? 'step' : undefined} className={`flex-1 border-t-4 pt-1.5 text-xs sm:text-sm ${i <= current ? 'border-teal' : 'border-edge'} ${i === current ? 'font-bold' : 'text-slate'}`}>
          <Num value={i + 1} />. {label}
        </li>
      ))}
    </ol>
  )
}

function Wizard({ pharmacyId }: { pharmacyId: string }) {
  const { t } = useI18n()
  const ti = t.pro.import
  const inputRef = useRef<HTMLInputElement>(null)
  const [step, setStep] = useState<Step>({ kind: 'file' })
  const [file, setFile] = useState<FileInfo | null>(null)
  const [review, setReview] = useState<Review | null>(null)
  const [reading, setReading] = useState(false)
  const [templateBusy, setTemplateBusy] = useState(false)
  const [fileError, setFileError] = useState<ImportFileErrorCode | null>(null)
  const [error, setError] = useState<string | null>(null)

  const restart = () => {
    setStep({ kind: 'file' })
    setFile(null)
    setReview(null)
    setFileError(null)
    setError(null)
  }

  const onFile = async (event: ChangeEvent<HTMLInputElement>) => {
    const chosen = event.target.files?.[0]
    if (!chosen) return
    setFileError(null)
    setReading(true)
    try {
      // Without the saved columns the detection still works.
      const [tables, layouts] = await Promise.all([extractTables(chosen), getImportLayouts(pharmacyId).catch(() => ({}))])
      setFile({ name: chosen.name, tables, best: bestTable(tables, layouts), layouts })
      setStep({ kind: 'columns' })
    } catch (e) {
      if (!(e instanceof ImportFileError)) console.error('[import]', e)
      setFileError(e instanceof ImportFileError ? e.code : 'unreadable')
    } finally {
      setReading(false)
      // The same file can be chosen again after fixing it.
      if (inputRef.current) inputRef.current.value = ''
    }
  }

  const onColumns = async (table: Table, analysis: Analysis) => {
    setError(null)
    const { rows, ignored } = toFileRows(table, analysis)
    if (rows.length === 0 || rows.length > MAX_IMPORT_ROWS) {
      setFileError(rows.length === 0 ? 'empty' : 'tooMany')
      setStep({ kind: 'file' })
      return
    }
    const signature = analysis.headerRow >= 0 ? signatureOf(table.rows[analysis.headerRow]) : ''
    // Only a convenience for next time: a failure must not stop the import (logged by the data layer).
    if (signature) void saveImportLayout(pharmacyId, signature, analysis.columns).catch(() => undefined)

    setStep({ kind: 'matching', done: 0, total: rows.length })
    try {
      const [matches, catalog, stock] = await Promise.all([
        matchImportRows(pharmacyId, rows, (done) => setStep({ kind: 'matching', done, total: rows.length })),
        getPharmacyCatalog(pharmacyId),
        getStock(pharmacyId),
      ])
      setReview({
        rows: rows.map((r, i) => toReviewRow(r, matches[i])),
        ignored,
        catalog,
        stock: new Map(stock.map((s) => [s.medicine_id, s.quantity])),
        stockIds: new Set(stock.map((s) => s.medicine_id)),
        stockPrices: new Map(stock.map((s) => [s.medicine_id, s.sale_price])),
        // The registry price is never a sale price (046): the pharmacy's own price only.
        official: new Map<string, number | null>(),
      })
      setStep({ kind: 'review' })
    } catch (e) {
      setError(proErrorMessage(e, t))
      setStep({ kind: 'columns' })
    }
  }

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

  return (
    <>
      <Steps current={STEP_INDEX[step.kind]} />
      {error && <Alert kind="error">{error}</Alert>}

      {step.kind === 'file' && (
        <>
          <Link to="/pro/stock/bgte" className="flex items-center gap-3 rounded-card border border-teal bg-teal-soft p-4 font-medium text-navy hover:border-teal-dark">
            <RefreshCw size={20} aria-hidden="true" className="shrink-0 text-teal-dark" />
            <span>
              {t.bgte.entryTitle}
              <span className="block text-sm font-normal text-slate">{t.bgte.entryHint}</span>
            </span>
          </Link>
          <section className="flex flex-col gap-4 rounded-card border border-edge bg-white p-4">
            <p>{ti.intro}</p>
            <p className="flex items-start gap-2 text-sm text-slate">
              <ShieldCheck size={18} aria-hidden="true" className="mt-0.5 shrink-0 text-teal-dark" />
              {ti.privacy}
            </p>
            <input ref={inputRef} type="file" accept={ACCEPTED_FILES} className="sr-only" tabIndex={-1} aria-hidden="true" onChange={(e) => void onFile(e)} />
            <Button type="button" loading={reading} loadingLabel={ti.reading} className="self-start" onClick={() => inputRef.current?.click()}>
              <FileUp size={18} aria-hidden="true" />
              {ti.chooseFile}
            </Button>
            {fileError && (
              <Alert kind="error">
                <Template text={ti.fileErrors[fileError]} values={{ max: <Num value={MAX_IMPORT_ROWS} /> }} />
              </Alert>
            )}
            <div className="flex flex-wrap items-center gap-3 border-t border-edge pt-4 text-sm text-slate">
              {ti.templateHint}
              <Button type="button" variant="secondary" loading={templateBusy} onClick={() => void downloadTemplate()}>
                <Download size={18} aria-hidden="true" />
                {ti.downloadTemplate}
              </Button>
            </div>
          </section>
          <LastImport pharmacyId={pharmacyId} />
        </>
      )}

      {file && step.kind === 'columns' && (
        <ColumnsStep tables={file.tables} initialTable={file.best} saved={file.layouts} onConfirm={(table, a) => void onColumns(table, a)} onBack={restart} />
      )}

      {step.kind === 'matching' && (
        <p role="status" className="inline-flex items-center gap-2 text-slate">
          <LoaderCircle size={18} aria-hidden="true" className="motion-safe:animate-spin" />
          <span>
            <Template text={ti.matching} values={{ done: <Num value={step.done} />, total: <Num value={step.total} /> }} />
          </span>
        </p>
      )}

      {review && step.kind === 'review' && (
        <ReviewStep
          pharmacyId={pharmacyId}
          stockIds={review.stockIds}
          rows={review.rows}
          ignored={review.ignored}
          catalog={review.catalog}
          onRows={(update) => setReview((r) => r && { ...r, rows: update(r.rows) })}
          onNext={() => setStep({ kind: 'apply' })}
          onBack={() => setStep({ kind: 'columns' })}
        />
      )}

      {review && file && step.kind === 'apply' && (
        <ApplyStep
          pharmacyId={pharmacyId}
          fileName={file.name}
          rows={review.rows}
          stock={review.stock}
          stockPrices={review.stockPrices}
          official={review.official}
          onDone={(result) => setStep({ kind: 'done', ...result })}
          onBack={() => setStep({ kind: 'review' })}
        />
      )}

      {step.kind === 'done' && (
        <section className="flex flex-col gap-3 rounded-card border border-edge bg-white p-4">
          <p className="inline-flex items-center gap-2 text-lg font-bold">
            <CircleCheck size={22} aria-hidden="true" className="text-teal-dark" />
            {ti.apply.doneTitle}
          </p>
          <p>
            <Template text={ti.apply.done} values={{ added: <Num value={step.added} />, updated: <Num value={step.updated} /> }} />
          </p>
          <div className="flex flex-wrap gap-2">
            <Link to="/pro/stock" className="inline-flex h-11 items-center rounded-control bg-navy px-4 font-medium text-white hover:bg-navy/90">
              {ti.apply.toStock}
            </Link>
            <Button type="button" variant="secondary" onClick={restart}>
              {ti.restart}
            </Button>
          </div>
        </section>
      )}
      {step.kind === 'done' && <LastImport pharmacyId={pharmacyId} />}
    </>
  )
}

/** Import the stock from a messy file (v2.8a). Owner only. Code-split. */
export default function ImportPage() {
  const { t } = useI18n()
  const { membership, loading } = useMembership()
  if (loading) return null
  if (!membership || membership.status !== 'active' || !isManagerRole(membership.role)) return <Navigate to="/pro/stock" replace />
  return (
    <ProPage title={t.pro.import.title} subtitle={<bdi>{membership.pharmacy.name}</bdi>} icon={FileUp}
      back="/pro/stock"
      trail={[
        { label: t.proNav.home, to: '/pro' },
        { label: t.proNav.stock, to: '/pro/stock' },
      ]}
    >
      <Wizard pharmacyId={membership.pharmacy_id} />
    </ProPage>
  )
}
