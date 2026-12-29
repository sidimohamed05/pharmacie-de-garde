import { Clock } from 'lucide-react'
import { useCallback, useEffect, useState } from 'react'
import { useLocation, useNavigate } from 'react-router'
import { Alert, Button } from '../components/Form'
import { Num, TimeOfDay } from '../components/Numbers'
import { Template } from '../components/Template'
import { BottomSheet } from '../components/ui/BottomSheet'
import { confirmShift, getShiftState, snoozeShift, type ShiftState } from '../data'
import { useOnline } from '../hooks/useOnline'
import { useI18n } from '../i18n/context'
import { nouakchottToday } from '../lib/days'
import { promptAt, refreshIn, SNOOZE_MINUTES } from '../lib/shifts'
import { proErrorMessage } from './errors'

/**
 * At the planned end of a shift (083): « shall we begin the next one? ». A sheet, or only a strip while selling,
 * once the sheet is put aside, or while the question is postponed. Nothing changes without a press.
 */
export function ShiftPrompt({ pharmacyId }: { pharmacyId: string }) {
  const { t } = useI18n()
  const ts = t.shifts
  const online = useOnline()
  const navigate = useNavigate()
  const { pathname } = useLocation()
  // skew: the server's clock less this device's.
  const [read, setRead] = useState<{ state: ShiftState; skew: number } | null>(null)
  const [now, setNow] = useState(() => Date.now())
  const [dismissed, setDismissed] = useState('')
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<string | null>(null)

  const load = useCallback(async () => {
    try {
      const state = await getShiftState(pharmacyId)
      setNow(Date.now())
      setRead({ state, skew: Date.parse(state.now) - Date.now() })
    } catch {
      // No answer, no right to write, or an older database: nothing is asked.
    }
  }, [pharmacyId])

  useEffect(() => {
    void load()
    const back = () => document.visibilityState === 'visible' && void load()
    document.addEventListener('visibilitychange', back)
    window.addEventListener('online', back)
    return () => {
      document.removeEventListener('visibilitychange', back)
      window.removeEventListener('online', back)
    }
  }, [load])

  useEffect(() => {
    if (!read) return
    const timer = window.setTimeout(() => void load(), refreshIn(read.state, Date.now() + read.skew))
    return () => window.clearTimeout(timer)
  }, [read, load])

  // The minutes on screen move between two readings.
  const waiting = !!read?.state.pending
  useEffect(() => {
    if (!waiting) return
    const timer = window.setInterval(() => setNow(Date.now()), 5000)
    return () => window.clearInterval(timer)
  }, [waiting])

  const prompt = read && promptAt(read.state, now + read.skew)
  if (!prompt) return null
  const { pending, late, wait } = prompt
  const key = `${pending.day}:${pending.shift_no}:${pending.snoozed_until}`
  const sheet = wait === 0 && dismissed !== key && pathname !== '/pro/sell'

  const act = async (action: () => Promise<void>, then?: () => void) => {
    if (busy) return
    setBusy(true)
    setError(null)
    try {
      await action()
      then?.()
    } catch (e) {
      setError(proErrorMessage(e, t))
    }
    await load()
    setBusy(false)
  }

  const start = () =>
    act(
      () => confirmShift(pharmacyId, pending.day, pending.shift_no),
      () => {
        const other = pending.day === nouakchottToday() ? '' : `p=custom&from=${pending.day}&to=${pending.day}&`
        navigate(`/pro/cash?${other}shift=${pending.shift_no}`)
      },
    )

  const postpone = (
    <div className="flex flex-col gap-1.5">
      <p className="text-sm font-medium">{ts.postpone}</p>
      <div className="flex gap-2">
        {SNOOZE_MINUTES.map((m) => (
          <button
            key={m}
            type="button"
            disabled={busy || !online}
            onClick={() => void act(() => snoozeShift(pharmacyId, pending.day, pending.shift_no, m))}
            className="min-h-11 flex-1 rounded-control border-2 border-edge bg-white font-bold text-navy disabled:opacity-50"
          >
            <Num value={m} />
          </button>
        ))}
      </div>
    </div>
  )

  const lateText = <Template text={ts.late} values={{ n: <Num value={late} /> }} />

  if (sheet) {
    return (
      <BottomSheet open onClose={() => setDismissed(key)} title={ts.ask}>
        <div className="flex flex-col gap-3">
          <p>
            <Template text={ts.ended} values={{ n: <Num value={pending.shift_no} />, time: <TimeOfDay iso={pending.planned_end} /> }} />
          </p>
          {late > 0 && <p className="font-bold text-warn-ink">{lateText}</p>}
          <p className="text-sm text-slate">
            <Template text={ts.until} values={{ time: <TimeOfDay iso={pending.expires_at} /> }} />
          </p>
          {!online && <Alert kind="error">{ts.offline}</Alert>}
          {error && <Alert kind="error">{error}</Alert>}
          <Button type="button" loading={busy} loadingLabel={t.common.loading} disabled={!online} onClick={() => void start()}>
            {ts.start}
          </Button>
          {postpone}
        </div>
      </BottomSheet>
    )
  }

  return (
    <div role="status" className="px-4 pt-3 lg:px-8">
      <div className="mx-auto flex max-w-5xl flex-wrap items-center gap-3 rounded-[20px] bg-warn-soft p-3 text-sm text-navy">
        <Clock size={22} aria-hidden="true" className="shrink-0 text-warn-ink" />
        <div className="min-w-0 flex-1">
          <p className="font-bold">{ts.ask}</p>
          <p>
            {lateText}
            {wait > 0 && (
              <>
                {' · '}
                <Template text={ts.askAgain} values={{ n: <Num value={wait} /> }} />
              </>
            )}
          </p>
          {error && <p className="font-semibold text-danger">{error}</p>}
          {!online && <p className="font-semibold">{ts.offline}</p>}
        </div>
        <Button type="button" loading={busy} loadingLabel={t.common.loading} disabled={!online} onClick={() => void start()}>
          {ts.startShort}
        </Button>
        {wait === 0 && <div className="basis-full">{postpone}</div>}
      </div>
    </div>
  )
}
