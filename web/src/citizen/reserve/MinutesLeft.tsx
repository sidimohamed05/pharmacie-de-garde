import { Plural } from '../../components/Template'
import { useI18n } from '../../i18n/context'

/** « 12 minutes » until `iso` (rounded up), or « less than a minute ». */
export function MinutesLeft({ iso, now }: { iso: string; now: number }) {
  const { t } = useI18n()
  const ms = Date.parse(iso) - now
  if (ms < 60_000) return <>{t.tracking.lessThanMinute}</>
  return <Plural n={Math.ceil(ms / 60_000)} forms={t.tracking.minutes} />
}
