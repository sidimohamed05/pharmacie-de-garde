import { ChevronDown, Trash2, TriangleAlert, WandSparkles } from 'lucide-react'
import { useState, type Dispatch, type InputHTMLAttributes, type KeyboardEvent, type ReactNode, type SetStateAction } from 'react'
import { Money, Num } from '../../components/Numbers'
import type { PriceMemory } from '../../data'
import { useI18n } from '../../i18n/context'
import { amountDraft } from '../../lib/amount'
import { nouakchottToday } from '../../lib/days'
import { maskExpiry, typedExpiry } from '../../lib/expiry'
import type { PricingRules } from '../bgte/rule'
import { lineDiscount, round2, round4, saleUnitOf } from './calc'
import { boxesOf, grossOf, ruleSaleOf, withRule, type EditLine } from './lines'
import { PriceHint } from './PriceHint'

/*
 * The lines of an invoice: what is always typed (medicine, quantity, purchase price, sale price, expiry), and under
 * « المزيد » what a paper invoice sometimes has (free boxes, batch, discount, amount, supplier's code, PVP). A table on a
 * wide screen, one card a line on a phone (the same inputs). Enter goes to the next cell, and from the last one of the
 * last line back to the search box.
 */

const columns = 'xl:grid-cols-[minmax(8rem,1fr)_5rem_6.5rem_6.5rem_7.5rem_7rem_2.5rem]'
const inputClass =
  'h-10 w-full min-w-0 rounded-control border border-edge bg-white px-2 text-navy read-only:bg-mist focus-visible:border-navy focus-visible:outline-2 focus-visible:outline-offset-0 focus-visible:outline-navy aria-invalid:border-danger'

const latin = (text: string) => text.replace(/[٠-٩]/g, (d) => String(d.charCodeAt(0) - 0x0660))

function Cell({ label, children }: { label: string; children: ReactNode }) {
  return (
    <label className="flex min-w-0 flex-col gap-1">
      {/* The column titles say it on a wide screen (not under « more »). */}
      <span className="text-xs font-medium text-slate xl:group-data-[main]:sr-only">{label}</span>
      {children}
    </label>
  )
}

function Input({ cell, ...input }: InputHTMLAttributes<HTMLInputElement> & { cell: string }) {
  return <input data-cell={cell} autoComplete="off" enterKeyHint="next" onFocus={(e) => e.target.select()} className={inputClass} {...input} />
}

export function InvoiceLines({
  lines,
  onChange,
  rules,
  seesCosts,
  memory,
  onDone,
}: {
  lines: EditLine[]
  onChange: Dispatch<SetStateAction<EditLine[]>>
  rules: PricingRules
  seesCosts: boolean
  /** Last purchase price of each medicine; empty for those who do not see costs. */
  memory: Record<string, PriceMemory>
  /** Enter in the last cell: on to the next product. */
  onDone: () => void
}) {
  const { t } = useI18n()
  const tp = t.purchases

  const nextCell = (e: KeyboardEvent<HTMLDivElement>) => {
    const target = e.target as HTMLElement
    if (e.key !== 'Enter' || !target.dataset.cell) return
    e.preventDefault()
    const cells = [...e.currentTarget.querySelectorAll<HTMLInputElement>('input[data-cell]:not([readonly])')]
    const next = cells[cells.indexOf(target as HTMLInputElement) + 1]
    if (next) next.focus()
    else onDone()
  }

  if (lines.length === 0) return <p className="rounded-card border border-dashed border-edge bg-white p-4 text-slate">{tp.noLines}</p>

  return (
    <section aria-label={tp.linesTitle} onKeyDown={nextCell} className="flex flex-col gap-2 xl:gap-0 xl:rounded-card xl:border xl:border-edge xl:bg-white xl:p-2">
      <div aria-hidden="true" className={`hidden gap-2 border-b border-edge px-1 pb-2 text-xs font-bold text-slate xl:grid ${columns}`}>
        <span>{tp.colName}</span>
        <span>{tp.colQty}</span>
        <span>{seesCosts && tp.colCost}</span>
        <span>{tp.colSale}</span>
        <span>{tp.colExpiry}</span>
        <span>{tp.colLot}</span>
      </div>
      {lines.map((line) => (
        <Row
          key={line.id}
          line={line}
          rules={rules}
          seesCosts={seesCosts}
          memory={line.medicineId ? memory[line.medicineId] : undefined}
          onPatch={(patch, repriced) =>
            onChange((all) => all.map((l) => (l.id !== line.id ? l : repriced ? withRule({ ...l, ...patch }, rules) : { ...l, ...patch })))
          }
          onRemove={() => onChange((all) => all.filter((l) => l.id !== line.id))}
        />
      ))}
    </section>
  )
}

function Row({
  line,
  rules,
  seesCosts,
  memory,
  onPatch,
  onRemove,
}: {
  line: EditLine
  rules: PricingRules
  seesCosts: boolean
  memory: PriceMemory | undefined
  /** `repriced`: the cost of a box changed, so a sale price nobody typed follows. */
  onPatch: (patch: Partial<EditLine>, repriced?: boolean) => void
  onRemove: () => void
}) {
  const { t } = useI18n()
  const tp = t.purchases
  const { paid, free, boxes } = boxesOf(line)
  const gross = grossOf(line)
  const discount = lineDiscount(gross, line.discount)
  const sale = saleUnitOf(boxes, line.sale)
  // The price on the paper is that of a box paid for.
  const unitCost = line.cost.per === 'unit' ? line.cost.text : gross !== null && paid ? String(round4(gross / paid)) : ''
  const discounted = !!discount.value
  const amount = discounted ? String(discount.net ?? '') : line.cost.per === 'total' ? line.cost.text : gross !== null ? String(gross) : ''
  const salePrice = line.sale.per === 'unit' ? line.sale.text : sale !== null ? String(sale) : ''
  const expiry = line.expiryText ?? (line.expiry ? `${line.expiry.slice(5, 7)}/${line.expiry.slice(0, 4)}` : '')
  // A typed date is judged once it is complete, or when the field is left.
  const [typing, setTyping] = useState(false)
  const typed = line.expiryText?.trim() ? typedExpiry(line.expiryText) : null
  const unreadable = !line.expiry && typed !== null
  const badExpiry = unreadable && (!typing || /^\d{2}\/\d{4}$/.test(line.expiryText ?? ''))
  const past = !!line.expiry && line.expiry < nouakchottToday()
  // What a box really costs: the amount over the paid and the free ones.
  const unit = discount.net !== null && boxes ? round2(discount.net / boxes) : null
  const loss = seesCosts && sale !== null && !!unit && sale < unit
  const rule = ruleSaleOf(line, rules)
  // Folded unless the line has one of them (imported, scanned); the user's choice wins afterwards.
  const [toggled, setToggled] = useState<boolean | null>(null)
  const extras = !!(line.free || line.discount.text || line.supplierCode || line.publicPrice || line.cost.per === 'total')
  const open = toggled ?? extras
  const noExpiry = !line.expiry && !unreadable

  return (
    <div
      data-line={line.id}
      className={`relative grid grid-cols-2 items-start gap-2 rounded-card border border-edge bg-white p-3 sm:grid-cols-4 xl:rounded-none xl:border-0 xl:border-b xl:px-1 xl:py-2 xl:last:border-b-0 ${columns}`}
    >
      <div className="flex min-w-0 flex-col gap-1 col-span-2 max-xl:pe-12 sm:col-span-4 xl:col-span-1">
        {line.medicineId === null ? (
          <Cell label={tp.newProduct}>
            <Input cell="name" dir="auto" maxLength={200} aria-label={tp.name} placeholder={tp.name} value={line.name} onChange={(e) => onPatch({ name: e.target.value })} />
          </Cell>
        ) : (
          <bdi className="font-bold break-words">{line.name}</bdi>
        )}
        {line.medicineId === null ? (
          <input
            dir="auto"
            autoComplete="off"
            maxLength={200}
            aria-label={tp.form}
            placeholder={tp.form}
            value={line.form}
            onChange={(e) => onPatch({ form: e.target.value })}
            className={inputClass}
          />
        ) : (
          line.form && (
            <bdi className="text-xs text-slate">{line.form}</bdi>
          )
        )}
        {line.medicineId === null && (
          <input
            dir="auto"
            autoComplete="off"
            maxLength={200}
            aria-label={tp.dci}
            placeholder={tp.dci}
            value={line.dci}
            onChange={(e) => onPatch({ dci: e.target.value })}
            className={inputClass}
          />
        )}
        {seesCosts && <PriceHint memory={memory} onUse={(cost) => onPatch({ cost: { text: String(cost), per: 'unit' } }, true)} />}
        {seesCosts && free > 0 && !!unit && (
          <p className="text-xs text-slate">
            {tp.boxCost}: <Money value={unit} />
          </p>
        )}
        {/* The line's amount, in sight while « more » is folded. */}
        {seesCosts && discount.net !== null && (
          <p className="text-xs text-slate">
            {tp.colAmount}: <Money value={discount.net} />
          </p>
        )}
        {line.note && <p className="rounded-control bg-mist p-1.5 text-xs">{line.note}</p>}
      </div>

      <div data-main className="group contents">
        <Cell label={tp.colQty}>
          <Input
            cell="quantity"
            inputMode="numeric"
            dir="ltr"
            value={line.quantity}
            onChange={(e) => onPatch({ quantity: latin(e.target.value).replace(/\D/g, '').slice(0, 6) }, true)}
          />
        </Cell>
        {seesCosts ? (
          <Cell label={tp.colCost}>
            <Input cell="cost" inputMode="decimal" dir="ltr" value={unitCost} onChange={(e) => onPatch({ cost: { text: amountDraft(e.target.value), per: 'unit' } }, true)} />
          </Cell>
        ) : (
          <div className="hidden xl:block" />
        )}
        <Cell label={tp.colSale}>
          <Input
            cell="sale"
            inputMode="decimal"
            dir="ltr"
            value={salePrice}
            onChange={(e) => onPatch({ sale: { text: amountDraft(e.target.value), per: 'unit' }, saleAuto: !e.target.value.trim() })}
          />
          {rule !== null && sale !== rule && (
            <button
              type="button"
              title={t.pro.stock.cost.applyRule}
              aria-label={`${t.pro.stock.cost.applyRule} (${rule})`}
              onClick={() => onPatch({ sale: { text: String(rule), per: 'unit' }, saleAuto: true })}
              className="inline-flex min-h-8 items-center gap-1 self-start rounded-control border border-edge px-2 text-xs font-medium hover:bg-mist"
            >
              <WandSparkles size={14} aria-hidden="true" />
              <Num value={rule} />
            </button>
          )}
          {line.currentPrice !== null && sale !== line.currentPrice && (
            <button
              type="button"
              onClick={() => onPatch({ sale: { text: String(line.currentPrice), per: 'unit' }, saleAuto: false })}
              className="inline-flex min-h-8 items-center gap-1 self-start rounded-control border border-edge px-2 text-xs font-medium hover:bg-mist"
            >
              {tp.currentPrice}: <Num value={line.currentPrice} />
            </button>
          )}
          {/* A warning only, without figures: the invoice can still be entered. */}
          {loss && (
            <span role="alert" className="inline-flex items-start gap-1 text-xs font-medium text-danger">
              <TriangleAlert size={14} aria-hidden="true" className="shrink-0" />
              {t.cart.loss}
            </span>
          )}
          {rule !== null && sale !== null && sale > rule && (
            <span className="inline-flex items-start gap-1 text-xs font-medium text-warn-ink">
              <TriangleAlert size={14} aria-hidden="true" className="shrink-0" />
              {t.pro.stock.cost.aboveRule}
            </span>
          )}
        </Cell>
        <Cell label={tp.colExpiry}>
          <Input
            cell="expiry"
            inputMode="numeric"
            dir="ltr"
            maxLength={10}
            placeholder={tp.expiryHint}
            onFocus={(e) => {
              setTyping(true)
              e.target.select()
            }}
            onBlur={() => setTyping(false)}
            aria-invalid={badExpiry || past || undefined}
            value={expiry}
            onChange={(e) => {
              const input = e.target
              const next = maskExpiry(input.value, expiry, input.selectionStart ?? input.value.length)
              // Written to the input here so that the cursor stays where the user is.
              input.value = next.text
              input.setSelectionRange(next.caret, next.caret)
              onPatch({ expiryText: next.text, expiry: typedExpiry(next.text).day })
            }}
          />
          {(badExpiry || past) && <span className="text-xs font-medium text-danger">{badExpiry ? tp.expiryProblem[typed?.problem ?? 'incomplete'].replace('{year}', nouakchottToday().slice(0, 4)) : t.expiry.inPast}</span>}
          {noExpiry && (
            <span className="inline-flex items-start gap-1 text-xs font-medium text-warn-ink">
              <TriangleAlert size={14} aria-hidden="true" className="shrink-0" />
              {tp.noExpiry}
            </span>
          )}
        </Cell>
        <Cell label={tp.colLot}>
          <Input cell="lot" dir="ltr" maxLength={40} value={line.lot} onChange={(e) => onPatch({ lot: e.target.value })} />
        </Cell>
      </div>

      <button
        type="button"
        aria-label={tp.removeLine}
        title={tp.removeLine}
        onClick={onRemove}
        className="inline-flex size-10 items-center justify-center justify-self-end rounded-control border border-edge text-danger hover:bg-mist max-xl:absolute max-xl:end-3 max-xl:top-3"
      >
        <Trash2 size={16} aria-hidden="true" />
      </button>

      <button
        type="button"
        aria-expanded={open}
        onClick={() => setToggled(!open)}
        className="col-span-2 inline-flex min-h-9 items-center gap-1 self-start justify-self-start rounded-control px-1 text-xs font-bold text-teal-dark hover:bg-mist sm:col-span-4 xl:col-span-7"
      >
        <ChevronDown size={14} aria-hidden="true" className={open ? 'rotate-180' : ''} />
        {tp.more}
      </button>
      {open && (
        <div className="col-span-2 grid grid-cols-2 items-start gap-2 sm:col-span-4 sm:grid-cols-3 xl:col-span-7 xl:grid-cols-5">
          <Cell label={tp.colFree}>
            <Input
              cell="free"
              inputMode="numeric"
              dir="ltr"
              value={line.free}
              onChange={(e) => onPatch({ free: latin(e.target.value).replace(/\D/g, '').slice(0, 6) }, true)}
            />
          </Cell>
          {seesCosts && (
            <>
              <Cell label={tp.colRemise}>
                <span className="flex gap-1">
                  <Input
                    cell="discount"
                    inputMode="decimal"
                    dir="ltr"
                    aria-invalid={discount.invalid || undefined}
                    value={line.discount.text}
                    onChange={(e) => onPatch({ discount: { ...line.discount, text: amountDraft(e.target.value) } }, true)}
                  />
                  <button
                    type="button"
                    aria-label={tp.toggleDiscount}
                    title={tp.toggleDiscount}
                    onClick={() => onPatch({ discount: { ...line.discount, kind: line.discount.kind === 'percent' ? 'amount' : 'percent' } }, true)}
                    className="h-10 shrink-0 rounded-control border border-edge bg-mist px-2 text-xs font-bold"
                  >
                    {line.discount.kind === 'percent' ? '%' : t.units.currency}
                  </button>
                </span>
                {discount.invalid && <span className="text-xs font-medium text-danger">{tp.lineDiscountInvalid}</span>}
              </Cell>
              <Cell label={tp.colAmount}>
                {/* Worked out from the price; typed directly when the paper gives only the amount. */}
                <Input
                  cell="amount"
                  inputMode="decimal"
                  dir="ltr"
                  readOnly={discounted}
                  value={amount}
                  onChange={(e) => onPatch({ cost: { text: amountDraft(e.target.value), per: 'total' } }, true)}
                />
              </Cell>
            </>
          )}
          <Cell label={tp.supplierCode}>
            <Input cell="supplierCode" dir="ltr" maxLength={40} value={line.supplierCode} onChange={(e) => onPatch({ supplierCode: e.target.value })} />
          </Cell>
          <Cell label={tp.publicPrice}>
            <Input cell="publicPrice" inputMode="decimal" dir="ltr" value={line.publicPrice} onChange={(e) => onPatch({ publicPrice: amountDraft(e.target.value) })} />
          </Cell>
        </div>
      )}
    </div>
  )
}
