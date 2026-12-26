import { Trash2, TriangleAlert, WandSparkles } from 'lucide-react'
import type { Dispatch, InputHTMLAttributes, KeyboardEvent, ReactNode, SetStateAction } from 'react'
import { Ltr, Money, Num } from '../../components/Numbers'
import type { PriceMemory } from '../../data'
import { useI18n } from '../../i18n/context'
import { amountDraft } from '../../lib/amount'
import { nouakchottToday } from '../../lib/days'
import { parseExpiry } from '../../lib/expiry'
import type { PricingRules } from '../bgte/rule'
import { markupPercent } from '../price'
import { lineDiscount, round2, round4, saleUnitOf } from './calc'
import { boxesOf, grossOf, ruleSaleOf, withRule, type EditLine } from './lines'
import { PriceHint } from './PriceHint'

/*
 * The lines of an invoice in the order of the paper one: medicine, quantity, batch, expiry, purchase price, discount,
 * amount, sale price. A table on a wide screen, one card a line on a phone (the same inputs). Enter goes to the next
 * cell, and from the last one of the last line back to the search box.
 */

const columns = 'xl:grid-cols-[minmax(7rem,1fr)_3.5rem_3.5rem_5rem_5.25rem_5.5rem_6.25rem_5.75rem_5.75rem_2.5rem]'
const inputClass =
  'h-10 w-full min-w-0 rounded-control border border-edge bg-white px-2 text-navy read-only:bg-mist focus-visible:border-navy focus-visible:outline-2 focus-visible:outline-offset-0 focus-visible:outline-navy aria-invalid:border-danger'

const latin = (text: string) => text.replace(/[٠-٩]/g, (d) => String(d.charCodeAt(0) - 0x0660))

function Cell({ label, children }: { label: string; children: ReactNode }) {
  return (
    <label className="flex min-w-0 flex-col gap-1">
      {/* The column titles say it on a wide screen. */}
      <span className="text-xs font-medium text-slate xl:sr-only">{label}</span>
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
        <span>{tp.colFree}</span>
        <span>{tp.colLot}</span>
        <span>{tp.colExpiry}</span>
        <span>{seesCosts && tp.colCost}</span>
        <span>{seesCosts && tp.colRemise}</span>
        <span>{seesCosts && tp.colAmount}</span>
        <span>{tp.colSale}</span>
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
  const badExpiry = !!line.expiryText?.trim() && !line.expiry
  const past = !!line.expiry && line.expiry < nouakchottToday()
  // What a box really costs: the amount over the paid and the free ones.
  const unit = discount.net !== null && boxes ? round2(discount.net / boxes) : null
  const profit = seesCosts && sale !== null && discount.net !== null && boxes ? round2(sale * boxes - discount.net) : null
  const rule = ruleSaleOf(line, rules)

  return (
    <div
      data-line={line.id}
      className={`grid grid-cols-2 items-start gap-2 rounded-card border border-edge bg-white p-3 sm:grid-cols-4 xl:rounded-none xl:border-0 xl:border-b xl:px-1 xl:py-2 xl:last:border-b-0 ${columns}`}
    >
      <div className="col-span-2 flex min-w-0 flex-col gap-1 sm:col-span-4 xl:col-span-1">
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
        {seesCosts && <PriceHint memory={memory} onUse={(cost) => onPatch({ cost: { text: String(cost), per: 'unit' } }, true)} />}
        <input
          dir="ltr"
          autoComplete="off"
          maxLength={40}
          aria-label={tp.supplierCode}
          placeholder={tp.supplierCode}
          value={line.supplierCode}
          onChange={(e) => onPatch({ supplierCode: e.target.value })}
          className="h-8 w-40 max-w-full rounded-control border border-edge bg-white px-2 text-xs text-navy"
        />
        {seesCosts && free > 0 && !!unit && (
          <p className="text-xs text-slate">
            {tp.boxCost}: <Money value={unit} />
          </p>
        )}
        {line.note && <p className="rounded-control bg-mist p-1.5 text-xs">{line.note}</p>}
        {profit !== null && unit !== null && (
          <p className={`text-xs font-semibold ${profit < 0 ? 'text-danger' : 'text-teal-dark'}`}>
            {profit < 0 ? tp.loss : tp.profit}: <Money value={Math.abs(profit)} />
            {unit > 0 && sale !== null && (
              <>
                {' '}
                <Ltr>
                  (<Num value={markupPercent(sale, unit)} />
                  %)
                </Ltr>
              </>
            )}
          </p>
        )}
      </div>

      <Cell label={tp.colQty}>
        <Input
          cell="quantity"
          inputMode="numeric"
          dir="ltr"
          value={line.quantity}
          onChange={(e) => onPatch({ quantity: latin(e.target.value).replace(/\D/g, '').slice(0, 6) }, true)}
        />
      </Cell>
      <Cell label={tp.colFree}>
        <Input
          cell="free"
          inputMode="numeric"
          dir="ltr"
          value={line.free}
          onChange={(e) => onPatch({ free: latin(e.target.value).replace(/\D/g, '').slice(0, 6) }, true)}
        />
      </Cell>
      <Cell label={tp.colLot}>
        <Input cell="lot" dir="ltr" maxLength={40} value={line.lot} onChange={(e) => onPatch({ lot: e.target.value })} />
      </Cell>
      <Cell label={tp.colExpiry}>
        <Input
          cell="expiry"
          inputMode="numeric"
          dir="ltr"
          maxLength={10}
          placeholder={tp.expiryHint}
          aria-invalid={badExpiry || past || undefined}
          value={expiry}
          onChange={(e) => onPatch({ expiryText: e.target.value, expiry: parseExpiry(e.target.value) ?? '' })}
        />
        {(badExpiry || past) && <span className="text-xs font-medium text-danger">{badExpiry ? t.pro.errors.invalid_expiry : t.expiry.inPast}</span>}
      </Cell>

      {seesCosts ? (
        <>
          <Cell label={tp.colCost}>
            <Input cell="cost" inputMode="decimal" dir="ltr" value={unitCost} onChange={(e) => onPatch({ cost: { text: amountDraft(e.target.value), per: 'unit' } }, true)} />
          </Cell>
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
      ) : (
        <div className="hidden xl:col-span-3 xl:block" />
      )}

      <Cell label={tp.colSale}>
        <Input
          cell="sale"
          inputMode="decimal"
          dir="ltr"
          value={salePrice}
          onChange={(e) => onPatch({ sale: { text: amountDraft(e.target.value), per: 'unit' }, saleAuto: false })}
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
        <span className="flex items-center gap-1 text-xs text-slate">
          <abbr title={tp.publicPrice} className="no-underline">
            PVP
          </abbr>
          <input
            inputMode="decimal"
            dir="ltr"
            autoComplete="off"
            aria-label={tp.publicPrice}
            value={line.publicPrice}
            onChange={(e) => onPatch({ publicPrice: amountDraft(e.target.value) })}
            className="h-8 w-full min-w-0 rounded-control border border-edge bg-white px-2 text-navy"
          />
        </span>
        {rule !== null && sale !== null && sale > rule && (
          <span className="inline-flex items-start gap-1 text-xs font-medium text-warn-ink">
            <TriangleAlert size={14} aria-hidden="true" className="shrink-0" />
            {t.pro.stock.cost.aboveRule}
          </span>
        )}
      </Cell>

      <button
        type="button"
        aria-label={tp.removeLine}
        title={tp.removeLine}
        onClick={onRemove}
        className="inline-flex size-10 items-center justify-center justify-self-end rounded-control border border-edge text-danger hover:bg-mist xl:mt-0"
      >
        <Trash2 size={16} aria-hidden="true" />
      </button>
    </div>
  )
}
