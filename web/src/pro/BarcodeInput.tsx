import { TextField } from '../components/Form'
import { useI18n } from '../i18n/context'

/** Optional barcode of a box. Typed by hand; spaces are removed by the server. */
export function BarcodeInput({ value, onChange, hint }: { value: string; onChange: (value: string) => void; hint?: string }) {
  const { t } = useI18n()
  return (
    <TextField
      label={t.pro.stock.barcode}
      dir="ltr"
      inputMode="numeric"
      autoComplete="off"
      value={value}
      onChange={(e) => onChange(e.target.value)}
      hint={hint}
    />
  )
}
