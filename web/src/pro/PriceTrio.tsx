import { TriangleAlert, WandSparkles } from 'lucide-react'
import { useEffect, useState } from 'react'
import { AmountEcho } from '../components/AmountEcho'
import { TextField } from '../components/Form'
import { Price } from '../components/Numbers'
import { Template } from '../components/Template'
import { useI18n } from '../i18n/context'
import { suggestSalePrice } from './bgte/rule'
import { useMembership } from './membership'
import { usePricingRules } from './pricingRules'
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
  line,
  hideCost = false,
}: {
  sale: string
  cost: string
  onSale: (value: string) => void
  onCost: (value: string) => void
  official?: number | null
  requiredSale?: boolean
  autoFocusSale?: boolean
  /**
   * A purchase line (056): each price also has its field « for the whole quantity ». `sale` and `cost` stay the
   * prices of one box; the parent keeps whichever was typed and works out the other (purchases/calc.ts).
   */
  line?: {
    quantity: number | null
    costTotal: string
    saleTotal: string
    onCostTotal: (value: string) => void
    onSaleTotal: (value: string) => void
    /** What a box really costs after the line's discount, as a share of `cost` (1 = no discount). */
    netFactor?: number
  }
  /** No purchase price at all (a worker who does not approve invoices and may not read it). */
  hideCost?: boolean
}) {
  const { t } = useI18n()
  const { membership } = useMembership()
  const tc = t.pro.stock.cost
  const ts = t.pro.stock
  const showPercent = membership?.role !== 'worker' && !hideCost
  const rules = usePricingRules(membership?.pharmacy.id)
  // The sale price was filled by the margin rule (046), not typed: it follows the purchase price until the user types it.
  const [ruleFilled, setRuleFilled] = useState(false)

  // The two fields typed last decide which one is worked out.
  const [driven, setDriven] = useState<Key[]>([])
  const [percentText, setPercentText] = useState('')

  const saleN = parsePrice(sale)
  const costN = parseCost(cost)
  // Profit and the margin rule are about what is really paid.
  const factor = line?.netFactor ?? 1
  const paid = (unit: number | null) => (unit === null ? null : factor === 1 ? unit : round2(unit * factor))
  const paidN = paid(costN)
  const worked = saleN !== null && paidN !== null && paidN > 0 ? String(markupPercent(saleN, paidN)) : ''
  const percentShown = driven.includes('percent') ? percentText : worked
  const saleInvalid = sale.trim() !== '' && saleN === null
  const costInvalid = cost.trim() !== '' && costN === null
  const ruleSale = suggestSalePrice(paidN, rules)
  // A discount typed after the price was filled: the rule's price follows it.
  useEffect(() => {
    if (ruleFilled && ruleSale !== null && sale !== String(ruleSale)) onSale(String(ruleSale))
    // Only the rule's own result moves the price.
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [ruleSale])
  const aboveRule = ruleSale !== null && saleN !== null && saleN > ruleSale
  const applyRule = () => {
    if (ruleSale === null) return
    onSale(String(ruleSale))
    setRuleFilled(true)
    touch('sale')
  }

  const touch = (key: Key): Key | undefined => {
    const next = [...driven.filter((k) => k !== key), key].slice(-2)
    setDriven(next)
    return next.find((k) => k !== key)
  }
  const percentNumber = (text: string): number | null => {
    const n = Number(text)
    return text !== '' && Number.isFinite(n) ? n : null
  }

  /** After the purchase price of one box changed (typed per box or as a total). */
  const followCost = (unit: number | null) => {
    const other = touch('cost')
    const p = percentNumber(percentText)
    if (showPercent && other === 'percent' && p !== null) {
      const c = paid(unit)
      if (c !== null) {
        const s = round2(c * (1 + p / 100))
        onSale(parsePrice(String(s)) !== null ? String(s) : '')
      }
    } else if (sale.trim() === '' || ruleFilled) {
      // The margin rule fills an empty sale price (and keeps following the purchase price while it is the rule's).
      const suggested = suggestSalePrice(paid(unit), rules)
      if (suggested !== null) {
        onSale(String(suggested))
        setRuleFilled(true)
      } else if (ruleFilled) {
        onSale('')
        setRuleFilled(false)
      }
    }
  }
  const changeCost = (text: string) => {
    const value = costDraft(text)
    onCost(value)
    followCost(parseCost(value))
  }
  const followSale = (s: number | null) => {
    setRuleFilled(false)
    const other = touch('sale')
    const p = percentNumber(percentText)
    if (showPercent && other === 'percent' && p !== null) {
      const c = s === null ? null : costFromMarkup(s, p)
      if (c !== null && factor > 0) onCost(String(round2(c / factor)))
    }
  }
  const changeSale = (text: string) => {
    const value = priceDraft(text)
    onSale(value)
    followSale(parsePrice(value))
  }
  const perBox = (total: number | null): number | null => (total === null || !line?.quantity ? null : round2(total / line.quantity))
  const changeCostTotal = (text: string) => {
    const value = costDraft(text)
    line?.onCostTotal(value)
    followCost(perBox(parseCost(value)))
  }
  const changeSaleTotal = (text: string) => {
    const value = costDraft(text)
    line?.onSaleTotal(value)
    followSale(perBox(parseCost(value)))
  }
  const changePercent = (raw: string) => {
    const text = raw
      .replace(/[٠-٩]/g, (d) => String(d.charCodeAt(0) - 0x0660))
      .replace(/[٫,]/g, '.')
      .replace(/[^\d.]/g, '')
      .slice(0, 7)
    setPercentText(text)
    // With only the percentage typed, the sale price (often pre-filled) is kept and the purchase price worked out.
    const other = touch('percent') ?? (saleN !== null ? 'sale' : costN !== null ? 'cost' : undefined)
    const p = percentNumber(text)
    if (p === null) return
    if (other === 'cost' && paidN !== null) {
      const s = round2(paidN * (1 + p / 100))
      if (parsePrice(String(s)) !== null) onSale(String(s))
    } else if (other === 'sale' && saleN !== null) {
      const c = costFromMarkup(saleN, p)
      if (c !== null && factor > 0) onCost(String(round2(c / factor)))
    }
  }

  return (
    <div className="flex flex-col gap-3">
      <div className={hideCost ? 'grid grid-cols-1 gap-3' : 'grid grid-cols-2 items-start gap-3'}>
        {!hideCost && (
        <TextField
          label={line ? tc.unitLabel : tc.label}
          inputMode="decimal"
          dir="ltr"
          autoComplete="off"
          value={cost}
          aria-invalid={costInvalid || undefined}
          onChange={(e) => changeCost(e.target.value)}
          hint={
            <>
              <AmountEcho text={cost} />
              {costInvalid ? <span className="font-medium text-danger">{tc.invalid}</span> : line ? undefined : tc.hint}
            </>
          }
        />
        )}
        <TextField
          label={`${line ? tc.saleUnitLabel : ts.price} (${t.units.currency})`}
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
            <>
            <AmountEcho text={sale} />
            {saleInvalid ? (
              <span className="font-medium text-danger">{ts.priceInvalid}</span>
            ) : official ? (
              <Template text={ts.priceOfficialHint} values={{ price: <Price value={official} /> }} />
            ) : undefined}
            </>
          }
        />
        {line && !hideCost && (
          <TextField
            label={`${tc.totalLabel} (${t.units.currency})`}
            inputMode="decimal"
            dir="ltr"
            autoComplete="off"
            value={line.costTotal}
            onChange={(e) => changeCostTotal(e.target.value)}
            hint={<AmountEcho text={line.costTotal} />}
          />
        )}
        {line && (
          <TextField
            label={`${tc.saleTotalLabel} (${t.units.currency})`}
            inputMode="decimal"
            dir="ltr"
            autoComplete="off"
            value={line.saleTotal}
            onChange={(e) => changeSaleTotal(e.target.value)}
            hint={<AmountEcho text={line.saleTotal} />}
          />
        )}
      </div>
      {(ruleFilled && ruleSale !== null && saleN === ruleSale) || (ruleSale !== null && saleN !== ruleSale) || aboveRule ? (
        <div className="flex flex-wrap items-center gap-2 text-sm">
          {ruleFilled && ruleSale !== null && saleN === ruleSale && (
            <span className="inline-flex items-center gap-1 rounded-control bg-mist px-2 py-1 font-medium text-navy">
              <WandSparkles className="size-4" aria-hidden />
              {tc.ruleBadge}
            </span>
          )}
          {ruleSale !== null && saleN !== ruleSale && (
            <button
              type="button"
              onClick={applyRule}
              className="inline-flex min-h-9 items-center gap-1 rounded-control border border-edge px-3 font-medium text-navy hover:bg-mist"
            >
              <WandSparkles className="size-4" aria-hidden />
              {tc.applyRule} (<Price value={ruleSale} />)
            </button>
          )}
          {aboveRule && (
            <span role="status" className="inline-flex items-center gap-1 rounded-control bg-warn-soft px-2 py-1 font-medium text-warn-ink">
              <TriangleAlert className="size-4" aria-hidden />
              {tc.aboveRule}
            </span>
          )}
        </div>
      ) : null}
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
      {!line && <p className="text-sm text-slate">{tc.saleVisible}</p>}
    </div>
  )
}

/** The confirmation text when saving would change the sale price already set, or null when it does not. */
export function priceChangeNotice(current: number | null | undefined, next: number | null, template: string): string | null {
  if (current === null || current === undefined || next === null || next === current) return null
  return template.replace('{from}', String(current)).replace('{to}', String(next))
}
