import { Check, PackagePlus, Trash2, X } from 'lucide-react'
import { useState } from 'react'
import { Button, Form, TextField } from '../../components/Form'
import { Money } from '../../components/Numbers'
import { Chip, ChipRow } from '../../components/ui/Chip'
import { useI18n } from '../../i18n/context'
import { amountDraft } from '../../lib/amount'
import { ExpiryField } from '../ExpiryField'
import { PriceTrio } from '../PriceTrio'
import { costTotalOf, invoiceTotals, lineDiscount, parseQuantity, priceSides } from './calc'
import { figuresOf, type EditLine } from './lines'

/**
 * One line of the invoice, being added or changed: quantity, purchase and sale prices (per box or for the line),
 * expected profit, batch number and expiry. Enter saves the line.
 */
export function LineForm({
  initial,
  editing,
  seesCosts,
  note,
  onSave,
  onCancel,
  onRemove,
}: {
  initial: EditLine
  /** true: the line is already in the invoice. */
  editing: boolean
  seesCosts: boolean
  /** Where the product came from (a reference list, another pharmacy's suggestion). */
  note?: string | null
  onSave: (line: EditLine) => void
  onCancel: () => void
  onRemove: () => void
}) {
  const { t } = useI18n()
  const tp = t.purchases
  const [line, setLine] = useState(initial)
  const set = (patch: Partial<EditLine>) => setLine((l) => ({ ...l, ...patch }))
  const quantity = parseQuantity(line.quantity)
  const cost = priceSides(quantity, line.cost)
  const sale = priceSides(quantity, line.sale)
  const figures = figuresOf(line)
  const totals = invoiceTotals([figures], 0)
  const gross = costTotalOf(quantity, line.cost)
  const discount = lineDiscount(gross, line.discount)
  const isNew = line.medicineId === null
  const valid = quantity !== null && (!isNew || line.name.trim().length >= 2) && !discount.invalid

  return (
    <Form
      onSubmit={(e) => {
        e.preventDefault()
        if (valid) onSave(line)
      }}
      className="flex flex-col gap-3 rounded-card border-2 border-teal bg-white p-4"
    >
      {isNew ? (
        <>
          <p className="inline-flex items-center gap-2 text-sm font-bold text-teal-dark">
            <PackagePlus size={18} aria-hidden="true" />
            {tp.newProduct}
          </p>
          <TextField label={tp.name} dir="auto" autoComplete="off" required maxLength={200} value={line.name} onChange={(e) => set({ name: e.target.value })} />
          <TextField label={tp.form} dir="auto" autoComplete="off" maxLength={200} value={line.form} onChange={(e) => set({ form: e.target.value })} />
        </>
      ) : (
        <div className="min-w-0">
          <p className="font-bold break-words">
            <bdi>{line.name}</bdi>
          </p>
          {line.form && (
            <p className="text-sm text-slate">
              <bdi>{line.form}</bdi>
            </p>
          )}
        </div>
      )}
      {note && <p className="rounded-control bg-mist p-2 text-sm">{note}</p>}
      <TextField
        label={tp.quantity}
        inputMode="numeric"
        dir="ltr"
        autoComplete="off"
        autoFocus
        required
        value={line.quantity}
        onChange={(e) => set({ quantity: e.target.value.replace(/[٠-٩]/g, (d) => String(d.charCodeAt(0) - 0x0660)).replace(/\D/g, '').slice(0, 6) })}
      />
      <PriceTrio
        hideCost={!seesCosts}
        requiredSale={false}
        cost={cost.unit}
        sale={sale.unit}
        onCost={(text) => set({ cost: { text, per: 'unit' } })}
        onSale={(text) => set({ sale: { text, per: 'unit' } })}
        line={{
          quantity,
          costTotal: cost.total,
          saleTotal: sale.total,
          onCostTotal: (text) => set({ cost: { text, per: 'total' } }),
          onSaleTotal: (text) => set({ sale: { text, per: 'total' } }),
          netFactor: gross && discount.net !== null ? discount.net / gross : 1,
        }}
      />
      {seesCosts && (
        <div className="flex flex-col gap-1">
          <TextField
            label={`${tp.lineDiscount} (${line.discount.kind === 'percent' ? '%' : t.units.currency})`}
            inputMode="decimal"
            dir="ltr"
            autoComplete="off"
            value={line.discount.text}
            aria-invalid={discount.invalid || undefined}
            onChange={(e) => set({ discount: { ...line.discount, text: amountDraft(e.target.value) } })}
            hint={discount.invalid ? <span className="font-medium text-danger">{tp.lineDiscountInvalid}</span> : undefined}
          />
          <ChipRow label={tp.lineDiscount}>
            {(['percent', 'amount'] as const).map((kind) => (
              <Chip key={kind} selected={line.discount.kind === kind} onClick={() => set({ discount: { ...line.discount, kind } })}>
                {tp.discountKinds[kind]}
              </Chip>
            ))}
          </ChipRow>
          {!discount.invalid && !!discount.value && discount.net !== null && (
            <p role="status" className="rounded-control bg-mist p-2 text-sm font-bold">
              {tp.netLine}: <Money value={discount.net} />
            </p>
          )}
        </div>
      )}
      {seesCosts && quantity !== null && totals.unpriced === 0 && (
        <p role="status" className={`rounded-control p-2 font-bold ${totals.profit < 0 ? 'bg-danger-soft text-danger' : 'bg-teal-soft text-navy'}`}>
          {totals.profit < 0 ? tp.loss : tp.lineProfit}: <Money value={Math.abs(totals.profit)} />
        </p>
      )}
      <TextField label={tp.lot} dir="ltr" autoComplete="off" maxLength={40} value={line.lot} onChange={(e) => set({ lot: e.target.value })} />
      <ExpiryField value={line.expiry} onChange={(expiry) => set({ expiry })} />
      <div className="flex flex-wrap gap-2">
        <Button type="submit" disabled={!valid}>
          <Check size={18} aria-hidden="true" />
          {editing ? tp.saveLine : tp.addLine}
        </Button>
        <Button type="button" variant="secondary" onClick={onCancel}>
          <X size={18} aria-hidden="true" />
          {t.ui.close}
        </Button>
        {editing && (
          <Button type="button" variant="secondary" onClick={onRemove}>
            <Trash2 size={18} aria-hidden="true" />
            {tp.removeLine}
          </Button>
        )}
      </div>
    </Form>
  )
}
