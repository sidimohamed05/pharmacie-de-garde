import { useState } from 'react'
import { TextField } from '../components/Form'
import { useI18n } from '../i18n/context'
import { costDraft, costFromMarkup, markupPercent, parseCost, parsePrice } from './price'

/**
 * Purchase price of the boxes being received (optional), or the profit percentage: typing one works out the
 * other from the sale price above it. Only the price is sent; the server keeps it with the batch.
 */
export function CostField({ salePrice, value, onChange }: { salePrice: string; value: string; onChange: (value: string) => void }) {
  const { t } = useI18n()
  const tc = t.pro.stock.cost
  const sale = parsePrice(salePrice)
  const cost = parseCost(value)
  // The percentage text while it is being typed; otherwise it is worked out from the two prices.
  const [typed, setTyped] = useState<string | null>(null)
  const worked = sale !== null && cost !== null ? String(markupPercent(sale, cost)) : ''
  const invalid = value.trim() !== '' && cost === null

  return (
    <div className="grid grid-cols-2 gap-3">
      <TextField
        label={tc.label}
        inputMode="decimal"
        dir="ltr"
        autoComplete="off"
        value={value}
        aria-invalid={invalid || undefined}
        onChange={(e) => {
          setTyped(null)
          onChange(costDraft(e.target.value))
        }}
        hint={invalid ? <span className="font-medium text-danger">{tc.invalid}</span> : tc.hint}
      />
      <TextField
        label={tc.percent}
        inputMode="decimal"
        dir="ltr"
        autoComplete="off"
        disabled={sale === null}
        value={typed ?? worked}
        onChange={(e) => {
          const text = e.target.value.replace(/[٠-٩]/g, (d) => String(d.charCodeAt(0) - 0x0660)).replace(/[٫,]/g, '.').replace(/[^\d.]/g, '').slice(0, 7)
          setTyped(text)
          const number = Number(text)
          if (sale !== null && text !== '' && Number.isFinite(number)) {
            const next = costFromMarkup(sale, number)
            if (next !== null) onChange(String(next))
          }
        }}
        hint={sale === null ? tc.needSale : tc.percentHint}
      />
    </div>
  )
}
