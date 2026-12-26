import { CheckCheck, FileSpreadsheet, LoaderCircle, TriangleAlert } from 'lucide-react'
import { useId, useState } from 'react'
import { Alert, Button } from '../../components/Form'
import { Money, Num } from '../../components/Numbers'
import { Plural } from '../../components/Template'
import { Chip, ChipRow } from '../../components/ui/Chip'
import { matchPurchaseRows, type PurchaseMatch } from '../../data'
import { useI18n } from '../../i18n/context'
import { proErrorMessage } from '../errors'
import { ACCEPTED_FILES, extractTables } from '../import/extract'
import { ImportFileError, type ImportFileErrorCode } from '../import/types'
import { lineDiscount, noDiscount, saleUnitOf, costTotalOf, type Typed } from './calc'
import { parseInvoiceTable, rowCost, type InvoiceRow, type ParsedInvoice } from './importInvoice'
import { emptyPrice, newLine, type EditLine } from './lines'

/** The server takes 300 lines per invoice. */
export const MAX_LINES = 300

const typed = (unit: number | null, total: number | null): Typed =>
  total !== null ? { text: String(total), per: 'total' } : unit !== null ? { text: String(unit), per: 'unit' } : emptyPrice

type Kind = ParsedInvoice['discountKind']

function toLine(row: InvoiceRow, match: PurchaseMatch | null, seesCosts: boolean, kind: Kind): EditLine {
  const sale = typed(row.sale, row.saleTotal)
  const cost = rowCost(row, kind)
  return {
    ...newLine({ medicineId: match?.medicine_id ?? null, name: match?.name ?? row.name, form: match ? match.form : row.form, price: match?.sale_price }),
    barcode: row.codes[0] ?? '',
    quantity: String(row.quantity),
    free: row.free ? String(row.free) : '',
    supplierCode: row.supplierCode,
    publicPrice: row.publicPrice === null ? '' : String(row.publicPrice),
    cost: seesCosts ? typed(cost.unit, cost.total) : emptyPrice,
    discount: seesCosts && kind && cost.discount !== null ? { kind, text: String(cost.discount) } : noDiscount,
    ...(sale.text ? { sale, saleAuto: false } : {}),
    expiry: row.expiry ?? '',
    lot: row.lot,
  }
}

/** A supplier's file → the lines of the draft: read here, shown, then « add all ». Nothing is saved yet. */
export function ImportLines({
  pharmacyId,
  supplierId,
  room,
  seesCosts,
  onAdd,
}: {
  pharmacyId: string
  /** The invoice's supplier: its own codes find the medicines. '' = not chosen yet. */
  supplierId: string
  /** How many lines the invoice can still take. */
  room: number
  seesCosts: boolean
  onAdd: (lines: EditLine[]) => void
}) {
  const { t } = useI18n()
  const tp = t.purchases
  const id = useId()
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<string | null>(null)
  const [preview, setPreview] = useState<{ parsed: ParsedInvoice; rows: InvoiceRow[]; matches: (PurchaseMatch | null)[]; ids: string[] } | null>(null)
  const [kind, setKind] = useState<Kind>(null)

  const read = async (file: File) => {
    setBusy(true)
    setError(null)
    setPreview(null)
    try {
      const tables = await extractTables(file)
      // The first sheet that names a product and a quantity, the largest of them.
      const parsed = tables
        .map(parseInvoiceTable)
        .filter((p): p is ParsedInvoice => p !== null)
        .sort((a, b) => b.rows.length - a.rows.length)[0]
      if (!parsed || parsed.rows.length === 0) setError(tp.importNoColumns)
      else {
        const rows = parsed.rows.slice(0, room)
        const matches = await matchPurchaseRows(
          pharmacyId,
          rows.map((r) => ({ name: r.name, codes: r.codes, supplier_code: r.supplierCode })),
          supplierId || null,
        )
        setKind(parsed.discountKind)
        setPreview({ parsed, rows, matches, ids: rows.map(() => crypto.randomUUID()) })
      }
    } catch (e) {
      const code: ImportFileErrorCode | null = e instanceof ImportFileError ? e.code : null
      setError(code ? tp.importErrors[code] : proErrorMessage(e, t))
    }
    setBusy(false)
  }

  const lines = preview?.rows.map((r, i) => ({ ...toLine(r, preview.matches[i] ?? null, seesCosts, kind), id: preview.ids[i] })) ?? []
  const newCount = lines.filter((l) => l.medicineId === null).length

  return (
    <div className="flex flex-col gap-3">
      <p className="text-sm text-slate">{tp.importHint}</p>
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
            <Plural n={lines.length} forms={tp.lines} />
            {newCount > 0 && (
              <span className="ms-2 font-medium text-slate">
                <Plural n={newCount} forms={tp.newProducts} />
              </span>
            )}
          </p>
          {preview.parsed.skipped > 0 && (
            <p className="text-sm text-slate">
              <Plural n={preview.parsed.skipped} forms={tp.skipped} />
            </p>
          )}
          {preview.parsed.badDates > 0 && (
            <p className="text-sm text-warn-ink">
              <Plural n={preview.parsed.badDates} forms={tp.badDates} />
            </p>
          )}
          {seesCosts && preview.parsed.discountGuessed && (
            <div className="flex flex-col gap-1">
              <p className="inline-flex items-start gap-1 text-sm text-warn-ink">
                <TriangleAlert size={14} aria-hidden="true" className="mt-0.5 shrink-0" />
                {tp.discountGuess}
              </p>
              <ChipRow label={tp.lineDiscount}>
                {(['percent', 'amount'] as const).map((value) => (
                  <Chip key={value} selected={kind === value} onClick={() => setKind(value)}>
                    {tp.discountKinds[value]}
                  </Chip>
                ))}
              </ChipRow>
            </div>
          )}
          {preview.parsed.rows.length > preview.rows.length && (
            <Alert kind="error">{tp.tooManyLines}</Alert>
          )}
          <ul className="max-h-72 divide-y divide-edge overflow-y-auto rounded-control border border-edge bg-white">
            {lines.map((l, i) => {
              const { quantity: paid, free } = preview.rows[i]
              const quantity = paid + free
              const cost = lineDiscount(costTotalOf(paid, l.cost), l.discount).net
              const sale = saleUnitOf(quantity, l.sale)
              return (
                <li key={l.id} className="flex items-start justify-between gap-3 p-2.5 text-sm">
                  <span className="min-w-0">
                    <bdi className="block font-semibold break-words">{l.name}</bdi>
                    {l.medicineId === null && (
                      <span className="inline-flex items-center gap-1 text-warn-ink">
                        <TriangleAlert size={14} aria-hidden="true" />
                        {tp.newProduct}
                      </span>
                    )}
                  </span>
                  <span className="flex shrink-0 flex-col items-end">
                    <span>
                      × <Num value={paid} />
                      {free > 0 && (
                        <span className="text-teal-dark">
                          {' '}
                          + <Num value={free} /> {tp.colFree}
                        </span>
                      )}
                    </span>
                    {seesCosts && cost !== null && (
                      <span>
                        {tp.buy}: <Money value={cost} />
                        {l.discount.text && (
                          <bdi dir="ltr" className="ms-1 text-slate">
                            (−{l.discount.text}
                            {l.discount.kind === 'percent' ? '%' : ''})
                          </bdi>
                        )}
                      </span>
                    )}
                    {sale !== null && (
                      <span className="text-slate">
                        {tp.sellUnit}: <Money value={sale} />
                      </span>
                    )}
                  </span>
                </li>
              )
            })}
          </ul>
          <Button
            type="button"
            onClick={() => {
              onAdd(lines)
              setPreview(null)
            }}
          >
            <CheckCheck size={18} aria-hidden="true" />
            {tp.addAll}
          </Button>
        </>
      )}
    </div>
  )
}
