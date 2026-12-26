import { ChevronDown } from 'lucide-react'
import { useId, useMemo, useState } from 'react'
import { localeOf, useI18n } from '../i18n/context'
import { nouakchottToday } from '../lib/days'
import { expiryProblem, monthEnd, monthEndIn } from '../lib/expiry'

const selectClass =
  'h-11 w-full appearance-none rounded-control border border-edge bg-white ps-3 pe-9 text-navy focus-visible:border-navy focus-visible:outline-2 focus-visible:outline-offset-0 focus-visible:outline-navy'
const YEARS_AHEAD = 12
const PRESET_MONTHS = [6, 12, 24, 36]

/**
 * Expiry date of a batch: the month and the year printed on the box, with four quick choices.
 * `value` is the last day of that month (YYYY-MM-DD), or '' while nothing is chosen. Optional (049), unless
 * `required` (dating boxes already in stock, where a past month is also accepted: `allowPast`).
 */
export function ExpiryField({
  value,
  onChange,
  required = false,
  allowPast = false,
}: {
  value: string
  onChange: (day: string) => void
  required?: boolean
  allowPast?: boolean
}) {
  const { t, lang } = useI18n()
  const id = useId()
  const tx = t.expiry
  const today = nouakchottToday()
  const [partial, setPartial] = useState({ month: '', year: '' })
  const month = value ? String(Number(value.slice(5, 7))) : partial.month
  const year = value ? value.slice(0, 4) : partial.year

  const monthNames = useMemo(() => {
    const locale = lang === 'ar' ? 'ar-MR-u-nu-latn' : localeOf(lang)
    const format = new Intl.DateTimeFormat(locale, { month: 'long', timeZone: 'UTC' })
    return Array.from({ length: 12 }, (_, i) => format.format(new Date(Date.UTC(2026, i, 1))))
  }, [lang])
  const firstYear = Number(today.slice(0, 4))
  const years = Array.from({ length: YEARS_AHEAD + 1 }, (_, i) => String(firstYear + i))

  const change = (nextMonth: string, nextYear: string) => {
    if (nextMonth && nextYear) onChange(monthEnd(Number(nextYear), Number(nextMonth)))
    else {
      setPartial({ month: nextMonth, year: nextYear })
      if (value) onChange('')
    }
  }
  const problem = value ? expiryProblem(value, today) : null

  return (
    <fieldset className="flex flex-col gap-2">
      <legend className="mb-1 text-sm font-medium">{required ? tx.field : tx.fieldOptional}</legend>
      <div className="grid grid-cols-2 gap-3">
        <div className="relative">
          <select id={`${id}-month`} aria-label={tx.month} className={selectClass} value={month} onChange={(e) => change(e.target.value, year)}>
            <option value="">{tx.month}</option>
            {monthNames.map((name, i) => (
              <option key={name} value={String(i + 1)}>
                {name}
              </option>
            ))}
          </select>
          <ChevronDown size={18} aria-hidden="true" className="pointer-events-none absolute inset-y-0 end-3 my-auto text-slate" />
        </div>
        <div className="relative">
          <select id={`${id}-year`} aria-label={tx.year} dir="ltr" className={selectClass} value={year} onChange={(e) => change(month, e.target.value)}>
            <option value="">{tx.year}</option>
            {years.map((y) => (
              <option key={y} value={y}>
                {y}
              </option>
            ))}
          </select>
          <ChevronDown size={18} aria-hidden="true" className="pointer-events-none absolute inset-y-0 end-3 my-auto text-slate" />
        </div>
      </div>
      <div role="group" aria-label={tx.quick} className="flex flex-wrap gap-2">
        {PRESET_MONTHS.map((months, i) => {
          const day = monthEndIn(months, today)
          return (
            <button
              key={months}
              type="button"
              aria-pressed={value === day}
              onClick={() => onChange(day)}
              className={`inline-flex min-h-11 items-center rounded-control border px-3 text-sm font-medium ${
                value === day ? 'border-teal bg-teal-soft text-navy' : 'border-edge bg-white text-slate hover:border-teal'
              }`}
            >
              {tx.presets[i]}
            </button>
          )
        })}
      </div>
      {value && !required && (
        <button type="button" className="min-h-11 self-start text-sm font-medium text-navy underline" onClick={() => change('', '')}>
          {tx.noDate}
        </button>
      )}
      {problem === 'past' ? (
        <p className="text-sm text-danger">{allowPast ? tx.pastAccepted : tx.inPast}</p>
      ) : (
        <p className="text-sm text-slate">{!value && (month || year) ? tx.required : tx.fieldHint}</p>
      )}
    </fieldset>
  )
}
