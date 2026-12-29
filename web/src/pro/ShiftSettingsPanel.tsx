import { Clock, Save } from 'lucide-react'
import { useEffect, useState, type FormEvent } from 'react'
import { Alert, Button, Form, TextField } from '../components/Form'
import { DateText, Num, TimeRange } from '../components/Numbers'
import { Template } from '../components/Template'
import { getShiftSettings, setShiftSettings, type ShiftPlan, type ShiftSettings } from '../data'
import { useI18n } from '../i18n/context'
import { SHIFT_DEFAULTS, shiftRanges, validShifts } from '../lib/shifts'
import { proErrorMessage } from './errors'

/** Owner / co-owner: how many shifts a day has and when they change (080). Applies from the next day. */
export function ShiftSettingsPanel({ pharmacyId }: { pharmacyId: string }) {
  const { t } = useI18n()
  const ts = t.shifts
  const [settings, setSettings] = useState<ShiftSettings | null>(null)
  const [starts, setStarts] = useState<string[]>(SHIFT_DEFAULTS[2])
  const [delay, setDelay] = useState('60')
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<string | null>(null)
  const [saved, setSaved] = useState(false)
  const [version, setVersion] = useState(0)

  useEffect(() => {
    let active = true
    getShiftSettings(pharmacyId).then(
      (s) => {
        if (!active) return
        setSettings(s)
        // The last thing asked for; never set: two shifts are proposed.
        const plan: ShiftPlan | null = s.pending ?? (s.configured ? s : null)
        if (plan) {
          setStarts(plan.starts)
          setDelay(String(plan.max_delay_minutes))
        }
      },
      (e: unknown) => active && setError(proErrorMessage(e, t)),
    )
    return () => {
      active = false
    }
  }, [pharmacyId, version, t])

  const minutes = delay === '' ? Number.NaN : Number(delay)
  const valid = validShifts(starts, minutes)

  const submit = async (event: FormEvent) => {
    event.preventDefault()
    if (!valid || busy) return
    setBusy(true)
    setError(null)
    setSaved(false)
    try {
      await setShiftSettings(pharmacyId, starts, minutes)
      setSaved(true)
      setVersion((v) => v + 1)
    } catch (e) {
      setError(proErrorMessage(e, t))
    } finally {
      setBusy(false)
    }
  }

  const ranges = (list: string[]) => (
    <ul className="flex flex-col gap-1">
      {shiftRanges(list).map((r, i) => (
        <li key={i} className="flex flex-wrap items-center gap-2">
          <Clock size={16} aria-hidden="true" className="shrink-0 text-navy" />
          <span className="font-semibold">
            <Template text={ts.shiftNo} values={{ n: <Num value={i + 1} /> }} />
          </span>
          {list.length === 1 ? <span>{ts.wholeDay}</span> : <TimeRange from={r.from} to={r.to} />}
        </li>
      ))}
    </ul>
  )

  return (
    <section className="flex flex-col gap-4 rounded-card border border-edge bg-white p-4">
      <h2 className="font-semibold">{ts.title}</h2>
      {settings && (
        <>
          <div className="flex flex-col gap-2 rounded-control bg-mist p-3 text-sm">
            <p className="font-semibold">{settings.configured ? ts.today : ts.notSet}</p>
            {settings.configured && ranges(settings.starts)}
            {settings.pending && (
              <>
                <p className="font-semibold text-warn-ink">
                  <Template text={ts.pending} values={{ day: <DateText day={settings.pending.effective_from} /> }} />
                </p>
                {ranges(settings.pending.starts)}
              </>
            )}
          </div>
          <Form onSubmit={submit} className="flex flex-col gap-4">
            <fieldset className="flex flex-col gap-2">
              <legend className="mb-1.5 text-sm font-medium">{ts.count}</legend>
              <div className="flex gap-2">
                {[1, 2, 3].map((n) => (
                  <label
                    key={n}
                    className={`flex min-h-11 flex-1 items-center justify-center gap-2 rounded-control border-2 font-bold ${starts.length === n ? 'border-navy' : 'border-edge'}`}
                  >
                    <input
                      type="radio"
                      name="shift-count"
                      className="size-4 accent-navy"
                      checked={starts.length === n}
                      onChange={() => {
                        setStarts(SHIFT_DEFAULTS[n])
                        setSaved(false)
                      }}
                    />
                    <Num value={n} />
                  </label>
                ))}
              </div>
            </fieldset>
            {starts.length > 1 && (
              <>
                {starts.map((time, i) => (
                  <TextField
                    key={`${starts.length}-${i}`}
                    label={ts.startOf.replace('{n}', String(i + 1))}
                    type="time"
                    dir="ltr"
                    required
                    value={time}
                    onChange={(e) => {
                      setStarts((list) => list.map((x, j) => (j === i ? e.target.value.slice(0, 5) : x)))
                      setSaved(false)
                    }}
                  />
                ))}
                <TextField
                  label={ts.delay}
                  inputMode="numeric"
                  dir="ltr"
                  value={delay}
                  onChange={(e) => {
                    setDelay(e.target.value.replace(/[٠-٩]/g, (d) => String(d.charCodeAt(0) - 0x0660)).replace(/\D/g, '').slice(0, 3))
                    setSaved(false)
                  }}
                  hint={ts.delayHint}
                />
              </>
            )}
            {valid ? (
              <div className="flex flex-col gap-2 rounded-control border border-edge p-3 text-sm">
                <p className="font-semibold">{ts.preview}</p>
                {ranges(starts)}
              </div>
            ) : (
              <Alert kind="error">{t.pro.errors.invalid_shifts}</Alert>
            )}
            <p className="text-sm text-slate">{ts.rules}</p>
            {error && <Alert kind="error">{error}</Alert>}
            {saved && <Alert kind="success">{ts.saved}</Alert>}
            <Button type="submit" loading={busy} loadingLabel={t.common.loading} disabled={!valid} className="self-start">
              <Save size={18} aria-hidden="true" />
              {ts.save}
            </Button>
          </Form>
        </>
      )}
      {!settings && error && <Alert kind="error">{error}</Alert>}
    </section>
  )
}
