import { useI18n } from '../i18n/context'
import { parseAmount } from '../lib/amount'
import { Num } from './Numbers'

/** « = 10,000 أوقية » under a money field: the number understood, before it is saved. */
export function AmountEcho({ text }: { text: string }) {
  const { t } = useI18n()
  const value = parseAmount(text)
  if (value === null) return null
  return (
    <span className="block font-semibold text-navy">
      = <Num value={value} options={{ maximumFractionDigits: 2 }} /> {t.units.currency}
    </span>
  )
}
