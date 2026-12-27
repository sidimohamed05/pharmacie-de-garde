import { TextField } from '../../components/Form'
import { EMAIL_CODE_LENGTH } from '../../data'
import { useI18n } from '../../i18n/context'
import { westernDigits } from '../../lib/amount'

/** The emailed code: digits only (Arabic digits accepted), pasted spaces removed, typed left to right. */
export function CodeField({ value, onChange }: { value: string; onChange: (code: string) => void }) {
  const { t } = useI18n()
  return (
    <TextField
      label={t.auth.codeLabel}
      dir="ltr"
      inputMode="numeric"
      autoComplete="one-time-code"
      required
      className="h-12 w-full rounded-control border border-edge bg-white px-3 text-center text-xl font-semibold tracking-[0.4em] tabular-nums text-navy focus-visible:border-navy focus-visible:outline-2 focus-visible:outline-navy"
      value={value}
      onChange={(e) => onChange(westernDigits(e.target.value).replace(/\D/g, '').slice(0, EMAIL_CODE_LENGTH))}
    />
  )
}
