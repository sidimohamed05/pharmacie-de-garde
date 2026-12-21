import type { ReactNode } from 'react'
import { localeOf, useI18n } from '../i18n/context'
import { useNow } from '../hooks/useNow'
import { formatPhone } from '../lib/format'

/*
 * Every number, phone or distance shown in the UI goes through these components.
 * They isolate the number from the surrounding text direction (RTL/LTR),
 * so "1.340 م" or "+222 22 45 67 89" never come out reversed.
 */

/** Left-to-right island, isolated from the surrounding bidi context. */
export function Ltr({ children, className }: { children: ReactNode; className?: string }) {
  return (
    <bdi dir="ltr" className={className} style={{ unicodeBidi: 'isolate' }}>
      {children}
    </bdi>
  )
}

/** A number formatted for the current language. */
export function Num({ value, options }: { value: number; options?: Intl.NumberFormatOptions }) {
  const { lang } = useI18n()
  return <Ltr>{new Intl.NumberFormat(localeOf(lang), options).format(value)}</Ltr>
}

/** Amount in ouguiya (MRU), always 2 decimals. */
export function Money({ value }: { value: number }) {
  const { t } = useI18n()
  return (
    <span className="whitespace-nowrap">
      <Num value={value} options={{ minimumFractionDigits: 2, maximumFractionDigits: 2 }} />{' '}
      {t.units.currency}
    </span>
  )
}

/** Official price (MRU): decimals only when there are some ("50 أوقية"). */
export function Price({ value }: { value: number }) {
  const { t } = useI18n()
  return (
    <span className="whitespace-nowrap">
      <Num value={value} options={{ maximumFractionDigits: 2 }} /> {t.units.currency}
    </span>
  )
}

/** Distance in meters; shown in km (1 decimal) from 1000 m. */
export function Distance({ meters }: { meters: number }) {
  const { t } = useI18n()
  const inKm = meters >= 1000
  return (
    <span className="whitespace-nowrap">
      <Num
        value={inKm ? meters / 1000 : Math.round(meters)}
        options={{ maximumFractionDigits: inKm ? 1 : 0 }}
      />{' '}
      {inKm ? t.units.kilometer : t.units.meter}
    </span>
  )
}

export function Phone({ value }: { value: string }) {
  return <Ltr className="whitespace-nowrap">{formatPhone(value)}</Ltr>
}

/** Time range "08:00 – 20:00", always LTR. Inputs are "HH:MM". */
export function TimeRange({ from, to }: { from: string; to: string }) {
  return (
    <Ltr className="whitespace-nowrap">
      {from} – {to}
    </Ltr>
  )
}

/** Time left, "29:05" (minutes:seconds), always LTR with fixed-width digits. Never below 0:00. */
export function Countdown({ ms }: { ms: number }) {
  const { lang } = useI18n()
  const seconds = Math.max(0, Math.floor(ms / 1000))
  const two = new Intl.NumberFormat(localeOf(lang), { minimumIntegerDigits: 2 })
  const one = new Intl.NumberFormat(localeOf(lang))
  return (
    <Ltr className="whitespace-nowrap tabular-nums">
      {one.format(Math.floor(seconds / 60))}:{two.format(seconds % 60)}
    </Ltr>
  )
}

/** Time of day ("08:05") from an ISO timestamp, in Nouakchott time (UTC+0), always LTR. */
export function TimeOfDay({ iso }: { iso: string }) {
  const { lang } = useI18n()
  const text = new Intl.DateTimeFormat(localeOf(lang), {
    hour: '2-digit',
    minute: '2-digit',
    hourCycle: 'h23',
    timeZone: 'Africa/Nouakchott',
  }).format(new Date(iso))
  return <Ltr className="whitespace-nowrap">{text}</Ltr>
}

/** A calendar day ("2026-12-10") written out: "jeudi 10 décembre". Arabic month names, Western digits. */
export function DateText({ day }: { day: string }) {
  const { lang } = useI18n()
  const locale = lang === 'ar' ? 'ar-MR-u-nu-latn' : localeOf(lang)
  const text = new Intl.DateTimeFormat(locale, {
    weekday: 'long',
    day: 'numeric',
    month: 'long',
    timeZone: 'UTC',
  }).format(new Date(`${day}T00:00:00Z`))
  return <span className="whitespace-nowrap">{text}</span>
}

/** Month of a day ("2026-03-01") written out: "mars 2026", "مارس 2026". */
export function MonthText({ day }: { day: string }) {
  const { lang } = useI18n()
  const locale = lang === 'ar' ? 'ar-MR-u-nu-latn' : localeOf(lang)
  const text = new Intl.DateTimeFormat(locale, { month: 'long', year: 'numeric', timeZone: 'UTC' }).format(new Date(`${day}T00:00:00Z`))
  return <span className="whitespace-nowrap">{text}</span>
}

/** Day with its year, for things that stay for years: "20 décembre 2026". */
export function DayText({ day }: { day: string }) {
  const { lang } = useI18n()
  const locale = lang === 'ar' ? 'ar-MR-u-nu-latn' : localeOf(lang)
  const text = new Intl.DateTimeFormat(locale, { day: 'numeric', month: 'long', year: 'numeric', timeZone: 'UTC' }).format(new Date(`${day}T00:00:00Z`))
  return <span className="whitespace-nowrap">{text}</span>
}

/** "2 hours ago" / « قبل ساعتين » from a time (ISO or ms), refreshed every 30 s. Arabic words, Western digits. */
export function Ago({ at }: { at: string | number }) {
  const { lang } = useI18n()
  const now = useNow(30_000)
  const minutes = Math.max(0, Math.round((now - (typeof at === 'number' ? at : Date.parse(at))) / 60_000))
  const hours = Math.floor(minutes / 60)
  const [value, unit]: [number, Intl.RelativeTimeFormatUnit] =
    minutes < 1 ? [0, 'second'] : minutes < 60 ? [minutes, 'minute'] : hours < 24 ? [hours, 'hour'] : [Math.floor(hours / 24), 'day']
  const text = new Intl.RelativeTimeFormat(lang === 'ar' ? 'ar-u-nu-latn' : localeOf(lang), { numeric: 'auto' }).format(-value, unit)
  return <bdi className="whitespace-nowrap">{text}</bdi>
}
