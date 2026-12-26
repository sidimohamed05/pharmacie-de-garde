import { AmountEcho } from '../components/AmountEcho'
import { TextField } from '../components/Form'
import { Price } from '../components/Numbers'
import { Template } from '../components/Template'
import { useI18n } from '../i18n/context'
import { parsePrice, priceDraft } from './price'

/**
 * Sale price input (MRU). `official`: the registry price, shown under the field
 * (the field is pre-filled with it by the caller, and can be changed).
 */
export function PriceField({
  value,
  onChange,
  official,
  autoFocus,
}: {
  value: string
  onChange: (value: string) => void
  official?: number | null
  autoFocus?: boolean
}) {
  const { t } = useI18n()
  const ts = t.pro.stock
  const invalid = value.trim() !== '' && parsePrice(value) === null
  return (
    <TextField
      label={`${ts.price} (${t.units.currency})`}
      inputMode="decimal"
      dir="ltr"
      required
      autoComplete="off"
      autoFocus={autoFocus}
      placeholder="150"
      value={value}
      aria-invalid={invalid || undefined}
      onChange={(e) => onChange(priceDraft(e.target.value))}
      hint={
        <>
        <AmountEcho text={value} />
        {invalid ? (
          <span className="font-medium text-danger">{ts.priceInvalid}</span>
        ) : official ? (
          <Template text={ts.priceOfficialHint} values={{ price: <Price value={official} /> }} />
        ) : (
          ts.priceHint
        )}
        </>
      }
    />
  )
}
