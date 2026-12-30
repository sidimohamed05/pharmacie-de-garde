import { Download } from 'lucide-react'
import { useState } from 'react'
import { Alert, Button } from '../../components/Form'
import { BottomSheet } from '../../components/ui/BottomSheet'
import type { Ticket } from '../../data'
import { useI18n } from '../../i18n/context'
import { proErrorMessage } from '../errors'
import { CustomRange, PERIOD_KINDS, type Period, type PeriodKind } from '../period'
import { presetPeriod } from '../presetPeriod'
import { downloadTickets } from './export'

/** The single export of the log: asks for the period, then downloads it. `fixed`: the dates are already set. */
export function ExportButton({
  ticketsFor,
  fixed,
  canSeeProfit,
  methodName,
}: {
  ticketsFor: (from: string, to: string) => Promise<Ticket[]>
  fixed: Period | null
  canSeeProfit: boolean
  methodName: (code: string) => string
}) {
  const { t, dir } = useI18n()
  const tt = t.transactions
  const [open, setOpen] = useState(false)
  const [custom, setCustom] = useState(false)
  const [busy, setBusy] = useState(false)
  const [message, setMessage] = useState<{ kind: 'error' | 'empty'; text: string } | null>(null)

  const run = async (from: string, to: string) => {
    if (busy) return
    setBusy(true)
    setMessage(null)
    try {
      const tickets = await ticketsFor(from, to)
      if (tickets.length === 0) return setMessage({ kind: 'empty', text: tt.empty })
      await downloadTickets(tickets, {
        t,
        rtl: dir === 'rtl',
        canSeeProfit,
        methodName,
        fileName: `dawai-transactions-${from === to ? from : `${from}_${to}`}.xlsx`,
      })
      setOpen(false)
    } catch (e) {
      setMessage({ kind: 'error', text: proErrorMessage(e, t) })
    } finally {
      setBusy(false)
    }
  }

  const press = () => {
    setMessage(null)
    setCustom(false)
    if (fixed) void run(fixed.from, fixed.to)
    else setOpen(true)
  }
  const choose = (kind: PeriodKind) => {
    setMessage(null)
    setCustom(kind === 'custom')
    if (kind === 'custom') return
    const period = presetPeriod(kind)
    void run(period.from, period.to)
  }

  const note = message && (message.kind === 'error' ? <Alert kind="error">{message.text}</Alert> : <p role="status" className="text-slate">{message.text}</p>)

  return (
    <div className="flex flex-col items-end gap-1">
      <Button type="button" variant="secondary" loading={busy && !open} loadingLabel={t.group.exporting} onClick={press}>
        <Download size={18} aria-hidden="true" />
        {tt.download}
      </Button>
      {!open && note}
      <BottomSheet open={open} onClose={() => setOpen(false)} title={tt.download}>
        <div className="flex flex-col gap-3">
          <p className="font-semibold">{tt.exportPick}</p>
          {PERIOD_KINDS.map((kind) => (
            <Button key={kind} type="button" variant="secondary" disabled={busy} aria-expanded={kind === 'custom' ? custom : undefined} onClick={() => choose(kind)}>
              {t.group.periods[kind]}
            </Button>
          ))}
          {custom && <CustomRange period={presetPeriod('7')} submit={tt.download} onApply={(from, to) => void run(from, to)} />}
          <p className="text-sm text-slate">{tt.exportFiltered}</p>
          {busy && (
            <p role="status" className="text-slate">
              {t.group.exporting}
            </p>
          )}
          {note}
        </div>
      </BottomSheet>
    </div>
  )
}
