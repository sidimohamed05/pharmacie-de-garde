import { useState } from 'react'
import { TextField } from '../components/Form'
import { Price } from '../components/Numbers'
import { Template } from '../components/Template'
import { useI18n } from '../i18n/context'
import { useMembership } from './membership'
import { costDraft, costFromMarkup, markupPercent, parseCost, parsePrice, priceDraft } from './price'

type Key = 'cost' | 'sale' | 'percent'

const round2 = (n: number) => Math.round(n * 100) / 100

/**
 * Purchase price, sale price and profit % of one box, linked: type any two and the third is worked out
 * (profit % = (sale − purchase) ÷ purchase). A worker gets the two prices only: no percentage, no profit.
 * `official`: the registry price, shown under the sale field. `requiredSale`: the sale price must be given.
 */
export function PriceTrio({
  sale,
  cost,
  onSale,
  onCost,
  official,
  requiredSale = true,
  autoFocusSale,
}: {
  sale: string
  cost: string
  onSale: (value: string) => void
  onCost: (value: string) => void
  official?: number | null
  requiredSale?: boolean
  autoFocusSale?: boolean
}) {
  const { t } = useI18n()
  const { membership } = useMembership()
  const tc = t.pro.stock.cost
  const ts = t.pro.stock
  const showPercent = membership?.role !== 'worker'

  // The two fields typed last decide which one is worked out.
  const [driven, setDriven] = useState<Key[]>([])
  const [percentText, setPercentText] = useState('')

  const saleN = parsePrice(sale)
  const costN = parseCost(cost)
  const worked = saleN !== null && costN !== null ? String(markupPercent(saleN, costN)) : ''
  const percentShown = driven.includes('percent') ? percentText : worked
  const saleInvalid = sale.trim() !== '' && saleN === null
  const costInvalid = cost.trim() !== '' && costN === null

  const touch = (key: Key): Key | undefined => {
    const next = [...driven.filter((k) => k !== key), key].slice(-2)
    setDriven(next)
    return next.find((k) => k !== key)
  }
  const percentNumber = (text: string): number | null => {
    const n = Number(text)
    return text !== '' && Number.isFinite(n) ? n : null
  }

  const changeCost = (text: string) => {
    const value = costDraft(text)
    onCost(value)
    const other = touch('cost')
    const p = percentNumber(percentText)
    if (showPercent && other === 'percent' && p !== null) {
      const c = parseCost(value)
      if (c !== null) {
        const s = round2(c * (1 + p / 100))
        onSale(parsePrice(String(s)) !== null ? String(s) : '')
      }
    }
  }
  const changeSale = (text: string) => {
    const value = priceDraft(text)
    onSale(value)
    const other = touch('sale')
    const p = percentNumber(percentText)
    if (showPercent && other === 'percent' && p !== null) {
      const s = parsePrice(value)
      const c = s === null ? null : costFromMarkup(s, p)
      if (c !== null) onCost(String(c))
    }
  }
  const changePercent = (raw: string) => {
    const text = raw.replace(/[٠-٩]/g, (d) => String(d.charCodeAt(0) - 0x0660)).replace(/[٫,]/g, '.').replace(/[^\d.]/g, '').slice(0, 7)
    setPercentText(text)
    // With only the percentage typed, the sale price (often pre-filled) is kept and the purchase price worked out.
    const other = touch('percent') ?? (saleN !== null ? 'sale' : costN !== null ? 'cost' : undefined)
    const p = percentNumber(text)
    if (p === null) return
    if (other === 'cost' && costN !== null) {
      const s = round2(costN * (1 + p / 100))
      if (parsePrice(String(s)) !== null) onSale(String(s))
    } else if (other === 'sale' && saleN !== null) {
      const c = costFromMarkup(saleN, p)
      if (c !== null) onCost(String(c))
    }
  }

  return (
    <div className="flex flex-col gap-3">
      <div className="grid grid-cols-2 gap-3">
        <TextField
          label={tc.label}
          inputMode="decimal"
          dir="ltr"
          autoComplete="off"
          value={cost}
          aria-invalid={costInvalid || undefined}
          onChange={(e) => changeCost(e.target.value)}
          hint={costInvalid ? <span className="font-medium text-danger">{tc.invalid}</span> : tc.hint}
        />
        <TextField
          label={`${ts.price} (${t.units.currency})`}
          inputMode="decimal"
          dir="ltr"
          required={requiredSale}
          autoComplete="off"
          autoFocus={autoFocusSale}
          placeholder="150"
          value={sale}
          aria-invalid={saleInvalid || undefined}
          onChange={(e) => changeSale(e.target.value)}
          hint={
            saleInvalid ? (
              <span className="font-medium text-danger">{ts.priceInvalid}</span>
            ) : official ? (
              <Template text={ts.priceOfficialHint} values={{ price: <Price value={official} /> }} />
            ) : undefined
          }
        />
      </div>
      {showPercent && (
        <TextField
          label={tc.percent}
          inputMode="decimal"
          dir="ltr"
          autoComplete="off"
          value={percentShown}
          onChange={(e) => changePercent(e.target.value)}
          hint={tc.percentHint}
        />
      )}
      <p className="text-sm text-slate">{tc.saleVisible}</p>
    </div>
  )
}

/** The confirmation text when saving would change the sale price already set, or null when it does not. */
export function priceChangeNotice(current: number | null | undefined, next: number | null, template: string): string | null {
  if (current === null || current === undefined || next === null || next === current) return null
  return template.replace('{from}', String(current)).replace('{to}', String(next))
}
