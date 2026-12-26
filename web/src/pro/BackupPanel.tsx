import { Cloud, Download } from 'lucide-react'
import { useState } from 'react'
import { Alert, Button } from '../components/Form'
import { Num } from '../components/Numbers'
import { Template } from '../components/Template'
import { useI18n } from '../i18n/context'
import { addDays, dayCount, isDay, nouakchottToday } from '../lib/days'
import { saveFile } from '../lib/saveFile'
import { buildBackup, MAX_BACKUP_DAYS, type BackupLabels } from './backup'
import { proErrorMessage } from './errors'
import type { Membership } from './membership'

const dateClass =
  'h-11 w-full rounded-control border border-edge bg-white px-3 text-navy tabular-nums focus-visible:border-navy focus-visible:outline-2 focus-visible:outline-offset-0 focus-visible:outline-navy'

/** Owner: « Backup of my data » (one Excel file) and a plain explanation of where the data lives. */
export function BackupPanel({ membership }: { membership: Membership }) {
  const { t, dir } = useI18n()
  const tb = t.backup
  const today = nouakchottToday()
  const [from, setFrom] = useState(() => addDays(today, -89))
  const [to, setTo] = useState(today)
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<string | null>(null)
  const [done, setDone] = useState(false)

  const valid = isDay(from) && isDay(to) && from <= to
  const days = valid ? dayCount(from, to) : 0
  const tooLong = valid && days > MAX_BACKUP_DAYS
  const problem = valid ? null : tb.invalidPeriod

  const labels: BackupLabels = {
    stock: { sheet: tb.stockSheet, headers: tb.stockHeaders },
    batches: { sheet: tb.batchesSheet, headers: tb.batchesHeaders, expired: tb.stateExpired, soon: tb.stateSoon, ok: tb.stateOk },
    sales: { sheet: tb.salesSheet, headers: t.stats.csvHeaders, sale: t.stats.csvSale, reservation: t.stats.csvReservation, return: t.stats.csvReturn },
    team: { sheet: tb.teamSheet, headers: tb.teamHeaders, owner: tb.owner, coOwner: tb.coOwner, worker: tb.worker, active: tb.active, pending: tb.pending },
    rightToLeft: dir === 'rtl',
  }

  const run = async () => {
    setBusy(true)
    setError(null)
    setDone(false)
    try {
      const blob = await buildBackup(membership.pharmacy_id, { from, to }, labels)
      await saveFile(blob, `dawai-backup-${today}.xlsx`)
      setDone(true)
    } catch (e) {
      setError(proErrorMessage(e, t))
    } finally {
      setBusy(false)
    }
  }

  return (
    <section className="flex flex-col gap-4 rounded-card border border-edge bg-white p-4">
      <h2 className="font-semibold">{tb.title}</h2>
      <p className="text-sm text-slate">{tb.intro}</p>

      <fieldset className="flex flex-col gap-2">
        <legend className="mb-1 text-sm font-medium">{tb.salesPeriod}</legend>
        <div className="grid grid-cols-2 gap-3">
          <label className="flex flex-col gap-1 text-sm">
            {tb.from}
            <input type="date" dir="ltr" className={dateClass} value={from} max={to || today} onChange={(e) => { setFrom(e.target.value); setDone(false) }} />
          </label>
          <label className="flex flex-col gap-1 text-sm">
            {tb.to}
            <input type="date" dir="ltr" className={dateClass} value={to} min={from} max={today} onChange={(e) => { setTo(e.target.value); setDone(false) }} />
          </label>
        </div>
        {tooLong && (
          <p className="text-sm text-danger">
            <Template text={tb.tooLong} values={{ max: <Num value={MAX_BACKUP_DAYS} /> }} />
          </p>
        )}
        {problem && <p className="text-sm text-danger">{problem}</p>}
      </fieldset>

      <Button type="button" loading={busy} loadingLabel={tb.preparing} disabled={!valid || tooLong} className="self-start" onClick={() => void run()}>
        <Download size={18} aria-hidden="true" />
        {tb.button}
      </Button>
      {done && <Alert kind="success">{tb.done}</Alert>}
      {error && <Alert kind="error">{error}</Alert>}

      <details className="rounded-control border border-edge p-3">
        <summary className="flex min-h-11 cursor-pointer items-center gap-2 font-medium">
          <Cloud size={18} aria-hidden="true" className="text-teal-dark" />
          {tb.whereTitle}
        </summary>
        <div className="mt-2 flex flex-col gap-2 text-sm">
          {tb.whereBody.map((p) => (
            <p key={p}>{p}</p>
          ))}
        </div>
      </details>
    </section>
  )
}
