import { useState, type FormEvent } from 'react'
import { useSearchParams } from 'react-router'
import { Button, Form } from '../components/Form'
import { Chip, ChipRow } from '../components/ui/Chip'
import { useI18n } from '../i18n/context'
import { addDays, dayCount, isDay, nouakchottToday } from '../lib/days'

/** Periods of the group pages (overview, transactions). Same limit as the server (366 days). */
export type PeriodKind = 'today' | '7' | '30' | '365' | 'custom'
export const PERIOD_KINDS: PeriodKind[] = ['today', '7', '30', '365', 'custom']
export const MAX_PERIOD_DAYS = 366

export type Period = { kind: PeriodKind; from: string; to: string }

/** Period kept in the URL (?p=30, ?p=custom&from=…&to=…): the back button and a reload keep it. */
export function usePeriod(initial: PeriodKind = 'today'): [Period, (next: Period) => void] {
  const [params, setParams] = useSearchParams()
  const today = nouakchottToday()
  const kind = (PERIOD_KINDS.find((p) => p === params.get('p')) ?? initial) as PeriodKind
  let period: Period
  if (kind === 'custom') {
    const from = params.get('from')
    const to = params.get('to')
    period =
      isDay(from) && isDay(to) && from <= to && dayCount(from, to) <= MAX_PERIOD_DAYS
        ? { kind, from, to }
        : { kind, from: addDays(today, -6), to: today }
  } else {
    period = { kind, from: kind === 'today' ? today : addDays(today, -(Number(kind) - 1)), to: today }
  }
  const set = (next: Period) =>
    setParams(
      (old) => {
        const out = new URLSearchParams(old)
        out.delete('from')
        out.delete('to')
        if (next.kind === initial) out.delete('p')
        else out.set('p', next.kind)
        if (next.kind === 'custom') {
          out.set('from', next.from)
          out.set('to', next.to)
        }
        return out
      },
      { replace: true },
    )
  return [period, set]
}

/** Chips + custom range form. */
export function PeriodPicker({ period, onChange }: { period: Period; onChange: (p: Period) => void }) {
  const { t } = useI18n()
  const today = nouakchottToday()
  const choose = (kind: PeriodKind) =>
    onChange(kind === 'custom' ? { kind, from: period.from, to: period.to } : { kind, from: kind === 'today' ? today : addDays(today, -(Number(kind) - 1)), to: today })
  return (
    <>
      <ChipRow label={t.stats.periodLabel}>
        {PERIOD_KINDS.map((p) => (
          <Chip key={p} selected={period.kind === p} onClick={() => choose(p)}>
            {t.group.periods[p]}
          </Chip>
        ))}
      </ChipRow>
      {period.kind === 'custom' && <CustomRange key={`${period.from}-${period.to}`} period={period} onApply={(from, to) => onChange({ kind: 'custom', from, to })} />}
    </>
  )
}

function CustomRange({ period, onApply }: { period: Period; onApply: (from: string, to: string) => void }) {
  const { t } = useI18n()
  const today = nouakchottToday()
  const [from, setFrom] = useState(period.from)
  const [to, setTo] = useState(period.to)
  const valid = isDay(from) && isDay(to) && from <= to && dayCount(from, to) <= MAX_PERIOD_DAYS
  const submit = (event: FormEvent) => {
    event.preventDefault()
    if (valid) onApply(from, to)
  }
  const input =
    'h-11 rounded-control border border-edge bg-white px-3 text-navy focus-visible:border-navy focus-visible:outline-2 focus-visible:outline-offset-0 focus-visible:outline-navy'
  return (
    <Form onSubmit={submit} className="flex flex-wrap items-end gap-3 rounded-card bg-white p-4">
      <label className="flex flex-col gap-1.5 text-sm font-medium">
        {t.stats.from}
        <input type="date" dir="ltr" required className={input} value={from} max={today} onChange={(e) => setFrom(e.target.value)} />
      </label>
      <label className="flex flex-col gap-1.5 text-sm font-medium">
        {t.stats.to}
        <input type="date" dir="ltr" required className={input} value={to} max={today} onChange={(e) => setTo(e.target.value)} />
      </label>
      <Button type="submit" disabled={!valid}>
        {t.stats.show}
      </Button>
      {!valid && isDay(from) && isDay(to) && <p className="basis-full text-sm text-danger">{t.stats.periodInvalid}</p>}
    </Form>
  )
}
