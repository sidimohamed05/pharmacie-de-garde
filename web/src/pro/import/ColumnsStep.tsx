import { ChevronDown, CircleCheck, History } from 'lucide-react'
import { useId, useState } from 'react'
import { Alert, Button } from '../../components/Form'
import { Num } from '../../components/Numbers'
import { Template } from '../../components/Template'
import { useI18n } from '../../i18n/context'
import { analyzeTable, analyzeWithHeader, type Analysis } from './analyze'
import { ROLES, type Columns, type Role, type Table } from './types'

const PREVIEW_ROWS = 6
const HEADER_CHOICES = 15
const selectClass =
  'h-11 w-full appearance-none rounded-control border ps-3 pe-9 text-sm font-semibold focus-visible:outline-2 focus-visible:outline-navy'

function Select({ className, children, ...props }: React.SelectHTMLAttributes<HTMLSelectElement>) {
  return (
    <span className="relative block">
      <select {...props} className={`${selectClass} ${className ?? 'border-edge bg-white'}`}>
        {children}
      </select>
      <ChevronDown size={16} aria-hidden="true" className="pointer-events-none absolute inset-y-0 end-3 my-auto" />
    </span>
  )
}

/** "This is what we understood": the owner checks, and corrects with one tap, what each column holds. */
export function ColumnsStep({
  tables,
  initialTable,
  saved,
  onConfirm,
  onBack,
}: {
  tables: Table[]
  initialTable: number
  saved: Record<string, Columns>
  onConfirm: (table: Table, analysis: Analysis) => void
  onBack: () => void
}) {
  const { t } = useI18n()
  const ti = t.pro.import
  const tc = ti.columns
  const id = useId()
  const [tableIndex, setTableIndex] = useState(initialTable)
  const table = tables[tableIndex]
  const [analysis, setAnalysis] = useState(() => analyzeTable(table, saved))
  // Recognised columns come first (a phone shows two at a time). The order does not move
  // while the owner corrects them.
  const [first, setFirst] = useState(() => Object.values(analysis.columns))
  const { columns, headerRow, start } = analysis

  const detect = (next: Analysis) => {
    setAnalysis(next)
    setFirst(Object.values(next.columns))
  }
  const chooseTable = (index: number) => {
    setTableIndex(index)
    detect(analyzeTable(tables[index], saved))
  }
  const assign = (column: number, role: Role | '') => {
    const next: Columns = {}
    for (const r of ROLES) if (r !== role && columns[r] !== undefined && columns[r] !== column) next[r] = columns[r]
    if (role) next[role] = column
    setAnalysis({ ...analysis, columns: next, reasons: {} })
  }

  const filled = table.rows.map((cells, index) => ({ cells, index })).filter((r) => r.cells.some(Boolean))
  const preview = filled.filter((r) => r.index >= start).slice(0, PREVIEW_ROWS)
  const headerChoices = filled.slice(0, HEADER_CHOICES)
  const width = Math.max(0, ...(headerRow >= 0 ? [table.rows[headerRow].length] : []), ...filled.map((r) => r.cells.length))
  const roleOf = (column: number) => ROLES.find((r) => columns[r] === column)
  // Columns without a title or any value say nothing.
  const shown = Array.from({ length: width }, (_, c) => c)
    .filter((c) => (headerRow >= 0 && table.rows[headerRow][c]) || filled.some((r) => r.index >= start && r.cells[c]))
    .sort((a, b) => Number(first.includes(b)) - Number(first.includes(a)) || a - b)
  const missing = columns.name === undefined ? tc.needName : columns.quantity === undefined ? tc.needQuantity : null

  return (
    <section className="flex flex-col gap-4 rounded-card border border-edge bg-white p-4">
      <div>
        <h2 className="text-lg font-bold">{tc.title}</h2>
        <p className="text-sm text-slate">{tc.hint}</p>
      </div>
      {Object.values(analysis.reasons).includes('saved') && (
        <p className="inline-flex items-center gap-2 text-sm text-teal-dark">
          <History size={16} aria-hidden="true" className="shrink-0" />
          {tc.saved}
        </p>
      )}

      <div className="grid gap-3 sm:grid-cols-2">
        {tables.length > 1 && (
          <label htmlFor={`${id}-table`} className="flex flex-col gap-1.5 text-sm font-medium">
            {tc.table}
            <Select id={`${id}-table`} value={tableIndex} onChange={(e) => chooseTable(Number(e.target.value))}>
              {tables.map((x, i) => (
                <option key={i} value={i}>
                  {x.title}
                </option>
              ))}
            </Select>
          </label>
        )}
        <label htmlFor={`${id}-header`} className="flex flex-col gap-1.5 text-sm font-medium">
          {tc.headerRow}
          <Select id={`${id}-header`} value={headerRow} onChange={(e) => detect(analyzeWithHeader(table, Number(e.target.value)))}>
            <option value={-1}>{tc.noHeader}</option>
            {headerChoices.map((r) => (
              <option key={r.index} value={r.index}>
                {tc.headerLine.replace('{line}', String(r.index + 1)).replace('{text}', r.cells.filter(Boolean).join(' · ').slice(0, 60))}
              </option>
            ))}
          </Select>
        </label>
      </div>

      <div className="overflow-x-auto rounded-control border border-edge">
        <table className="w-full border-collapse text-sm">
          <thead>
            <tr>
              {shown.map((c) => {
                const role = roleOf(c)
                const title = headerRow >= 0 ? table.rows[headerRow][c] : ''
                return (
                  <th key={c} scope="col" className="min-w-44 p-2 text-start align-bottom font-normal">
                    <span className="mb-1 block truncate text-xs text-slate" title={title}>
                      {title ? <bdi>{title}</bdi> : <Template text={tc.column} values={{ n: <Num value={c + 1} /> }} />}
                    </span>
                    <Select
                      aria-label={title || tc.column.replace('{n}', String(c + 1))}
                      value={role ?? ''}
                      onChange={(e) => assign(c, e.target.value as Role | '')}
                      className={role ? 'border-teal! bg-teal-soft! text-navy' : 'border-edge! bg-white! text-slate'}
                    >
                      <option value="">{tc.unused}</option>
                      {ROLES.map((r) => (
                        <option key={r} value={r}>
                          {ti.roles[r]}
                        </option>
                      ))}
                    </Select>
                  </th>
                )
              })}
            </tr>
          </thead>
          <tbody className="divide-y divide-edge">
            {preview.map((r) => (
              <tr key={r.index}>
                {shown.map((c) => (
                  <td key={c} className={`max-w-64 truncate px-3 py-2 ${roleOf(c) ? '' : 'text-slate'}`}>
                    <bdi>{r.cells[c]}</bdi>
                  </td>
                ))}
              </tr>
            ))}
          </tbody>
        </table>
      </div>

      {missing && <Alert kind="info">{missing}</Alert>}
      <div className="flex flex-wrap gap-2">
        <Button type="button" disabled={missing !== null} onClick={() => onConfirm(table, analysis)}>
          <CircleCheck size={18} aria-hidden="true" />
          {tc.confirm}
        </Button>
        <Button type="button" variant="secondary" onClick={onBack}>
          {ti.restart}
        </Button>
      </div>
    </section>
  )
}
