import { Download } from 'lucide-react'
import { useState } from 'react'
import { Alert, Button } from '../../components/Form'
import { Ltr, Num, Price, TimeOfDay } from '../../components/Numbers'
import { Template } from '../../components/Template'
import { getCashDay, type ShiftFigures, type ShiftReport } from '../../data'
import { useI18n } from '../../i18n/context'
import { dayTotals } from '../../lib/shifts'
import { buildWorkbook } from '../../lib/xlsx'
import { proErrorMessage } from '../errors'
import { downloadBlob } from '../import/template'
import { closesSheet } from './sheets'

type Totals = Pick<ShiftFigures, 'operations' | 'sales' | 'returns' | 'cash_expected' | 'profit'>

function Figures({ figures }: { figures: Totals }) {
  const { t } = useI18n()
  const ts = t.shifts
  const rows = [
    { label: ts.sales, value: <Price value={figures.sales} /> },
    { label: ts.cash, value: <Price value={figures.cash_expected} /> },
    ...(figures.profit === null ? [] : [{ label: ts.profit, value: <Price value={figures.profit} /> }]),
    { label: t.till.operations, value: <Num value={figures.operations} /> },
    ...(figures.returns ? [{ label: t.returns.total, value: <Price value={-figures.returns} /> }] : []),
  ]
  return (
    <dl className="flex flex-col gap-1 text-sm">
      {rows.map((r) => (
        <div key={r.label} className="flex justify-between gap-2">
          <dt className="text-slate">{r.label}</dt>
          <dd className="font-bold">{r.value}</dd>
        </div>
      ))}
    </dl>
  )
}

/** The financial report of a day with several shifts, shift by shift, and its Excel file. */
export function ShiftFiguresList({ pharmacyId, day, report, name }: { pharmacyId: string; day: string; report: ShiftReport; name: (code: string) => string }) {
  const { t, dir } = useI18n()
  const ts = t.shifts
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<string | null>(null)
  const total = dayTotals(report.shifts)

  const exportExcel = async () => {
    setBusy(true)
    setError(null)
    try {
      const { closes } = await getCashDay(pharmacyId, day)
      const methods = [...new Set(report.shifts.flatMap((s) => s.methods.map((m) => m.method)))]
      const profit = total.profit !== null
      const time = (iso: string) => new Date(iso).toISOString().slice(11, 16)
      const figures = (f: Totals) => [f.operations, f.sales, f.returns, f.cash_expected, ...(profit ? [f.profit] : [])]
      const blob = await buildWorkbook([
        {
          name: ts.report,
          rightToLeft: dir === 'rtl',
          headers: [t.till.date, ts.shift, ts.from, ts.to, t.till.operations, ts.sales, t.returns.total, ts.cash, ...(profit ? [ts.profit] : []), ...methods.map(name)],
          rows: [
            ...report.shifts.map((s) => [
              day,
              s.shift_no,
              time(s.from_at),
              time(s.to_at),
              ...figures(s),
              ...methods.map((m) => s.methods.find((x) => x.method === m)?.amount ?? 0),
            ]),
            [
              day,
              ts.wholeDay,
              null,
              null,
              ...figures(total),
              ...methods.map((m) => report.shifts.reduce((cents, s) => cents + Math.round((s.methods.find((x) => x.method === m)?.amount ?? 0) * 100), 0) / 100),
            ],
          ],
        },
        closesSheet(closes, t, dir, name),
      ])
      downloadBlob(blob, `dawai-shifts-${day}.xlsx`)
    } catch (e) {
      setError(proErrorMessage(e, t))
    } finally {
      setBusy(false)
    }
  }

  return (
    <section className="flex flex-col gap-3 rounded-card border border-edge bg-white p-4">
      <h2 className="text-lg font-bold">{ts.report}</h2>
      <ul className="grid gap-2 sm:grid-cols-2">
        {report.shifts.map((s) => (
          <li key={s.shift_no} className="flex flex-col gap-2 rounded-control border border-edge p-3">
            <p className="flex flex-wrap justify-between gap-2 font-bold">
              <span>
                <Template text={ts.shiftNo} values={{ n: <Num value={s.shift_no} /> }} />
              </span>
              <Ltr className="whitespace-nowrap">
                <TimeOfDay iso={s.from_at} /> – <TimeOfDay iso={s.to_at} />
              </Ltr>
            </p>
            <Figures figures={s} />
            {s.methods.length > 0 && (
              <p className="flex flex-wrap gap-x-3 border-t border-edge pt-2 text-sm">
                {s.methods.map((m) => (
                  <span key={m.method}>
                    <span className="text-slate">{name(m.method)}</span> <Price value={m.amount} />
                  </span>
                ))}
              </p>
            )}
            {!!s.uncosted_sales && (
              <p className="text-xs text-warn-ink">
                <Template text={ts.uncosted} values={{ n: <Num value={s.uncosted_sales} /> }} />
              </p>
            )}
            <p className="text-xs text-slate">{s.closes ? <Template text={ts.closings} values={{ n: <Num value={s.closes} /> }} /> : ts.notClosed}</p>
          </li>
        ))}
      </ul>
      <div className="flex flex-col gap-2 rounded-control bg-mist p-3">
        <p className="font-bold">{ts.dayTotal}</p>
        <Figures figures={total} />
      </div>
      {error && <Alert kind="error">{error}</Alert>}
      <Button type="button" variant="secondary" loading={busy} className="self-start" onClick={() => void exportExcel()}>
        <Download size={18} aria-hidden="true" />
        {t.till.export}
      </Button>
    </section>
  )
}
