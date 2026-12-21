import { useEffect, useState } from 'react'
import { CalendarClock } from 'lucide-react'
import { Button } from '../components/Form'
import { MonthText } from '../components/Numbers'
import { Plural, Template } from '../components/Template'
import { addSalesPartitions, getSalesPartitions, type SalesPartitions } from '../data'
import { useI18n } from '../i18n/context'
import { proErrorMessage } from '../pro/errors'

const MONTHS_TO_ADD = 12

/**
 * Supervisor panel, every page: warns when fewer than 6 months of the sales record are ready ahead
 * (029). Says nothing otherwise, and nothing if the check itself fails (logged by the data layer).
 */
export function SalesPartitionsAlert() {
  const { t } = useI18n()
  const ta = t.admin.salesPartitions
  const [status, setStatus] = useState<SalesPartitions | null>(null)
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<string | null>(null)
  const [added, setAdded] = useState(false)

  useEffect(() => {
    let active = true
    getSalesPartitions()
      .then((s) => active && setStatus(s))
      .catch(() => undefined)
    return () => {
      active = false
    }
  }, [])

  if (added) {
    return (
      <p role="status" className="mx-4 mt-4 rounded-card bg-white p-4 text-sm text-teal-dark lg:mx-8">
        {status?.last_month ? <Template text={ta.added} values={{ month: <MonthText day={status.last_month} /> }} /> : null}
      </p>
    )
  }
  if (!status || !status.warning) return null

  return (
    <section role="alert" className="mx-4 mt-4 flex flex-col gap-3 rounded-card border border-warn-ink/40 bg-warn-soft p-4 text-warn-ink lg:mx-8">
      <h2 className="flex items-center gap-2 font-bold">
        <CalendarClock size={20} aria-hidden="true" className="shrink-0" />
        {ta.title}
      </h2>
      <p className="text-sm">
        {status.last_month ? (
          <Template
            text={ta.until}
            values={{ month: <MonthText day={status.last_month} />, left: <Plural n={status.months_left} forms={ta.months} /> }}
          />
        ) : (
          ta.thisMonthMissing
        )}{' '}
        {ta.why}
      </p>
      {error && <p className="text-sm text-danger">{error}</p>}
      <div>
        <Button
          type="button"
          loading={busy}
          loadingLabel={t.common.loading}
          onClick={async () => {
            setBusy(true)
            setError(null)
            try {
              setStatus(await addSalesPartitions(MONTHS_TO_ADD))
              setAdded(true)
            } catch (e) {
              setError(proErrorMessage(e, t))
            } finally {
              setBusy(false)
            }
          }}
        >
          <Plural n={MONTHS_TO_ADD} forms={ta.add} />
        </Button>
      </div>
    </section>
  )
}
