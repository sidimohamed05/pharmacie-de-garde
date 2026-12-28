import { Minus, Plus, Tag, Trash2, TriangleAlert, Undo2 } from 'lucide-react'
import { useState } from 'react'
import { AmountEcho } from '../../components/AmountEcho'
import { TextField } from '../../components/Form'
import { Num, Price } from '../../components/Numbers'
import { Template } from '../../components/Template'
import { useI18n } from '../../i18n/context'
import { amountDraft } from '../../lib/amount'
import { MAX_BOXES, type PricedLine, type Totals, type useCart } from './useCart'

const step =
  'flex size-11 shrink-0 items-center justify-center rounded-control border border-edge bg-white text-navy hover:border-teal hover:bg-teal-soft disabled:cursor-not-allowed disabled:opacity-50'
const link = 'inline-flex min-h-11 items-center gap-1 rounded-control px-2 text-sm font-semibold text-teal-dark hover:bg-mist'

type Actions = ReturnType<typeof useCart>

function Line({ line, actions }: { line: PricedLine; actions: Actions }) {
  const { t } = useI18n()
  const tc = t.cart
  const [editing, setEditing] = useState(false)
  const changed = line.list !== null && line.unit !== null && line.unit !== line.list
  const needsPrice = line.list === null
  return (
    <li className="flex flex-col gap-2 rounded-card border border-edge bg-white p-3">
      <div className="flex items-start gap-2">
        <div className="min-w-0 flex-1">
          <p className="font-bold">
            <bdi dir="ltr">{line.item.name}</bdi>
            {line.item.form && (
              <span className="font-normal text-slate">
                {' · '}
                <bdi dir="ltr">{line.item.form}</bdi>
              </span>
            )}
          </p>
          <p className="flex flex-wrap items-baseline gap-x-2 text-sm">
            <span className="text-slate">{tc.unit}</span>
            {line.unit === null ? (
              <span className="font-semibold text-warn-ink">{tc.noPrice}</span>
            ) : (
              <span className="text-base font-bold">
                <Price value={line.unit} />
              </span>
            )}
            {changed &&
              (line.unit! < line.list! ? (
                <s className="text-slate" title={tc.registered}>
                  <span className="sr-only">{tc.registered} </span>
                  <Price value={line.list!} />
                </s>
              ) : (
                <span className="text-slate">
                  {tc.registered} <Price value={line.list!} />
                </span>
              ))}
          </p>
        </div>
        <button type="button" className={step} aria-label={tc.remove.replace('{name}', line.item.name)} onClick={() => actions.remove(line.medicine_id)}>
          <Trash2 size={18} aria-hidden="true" />
        </button>
      </div>

      <div className="flex flex-wrap items-center justify-between gap-2">
        <div dir="ltr" className="flex items-center gap-2">
          <button type="button" className={step} aria-label={t.pro.stock.decrease} disabled={line.quantity <= 1} onClick={() => actions.update(line.medicine_id, { quantity: line.quantity - 1 })}>
            <Minus size={18} aria-hidden="true" />
          </button>
          <span className="w-10 text-center text-xl font-semibold tabular-nums" aria-live="polite">
            <Num value={line.quantity} />
          </span>
          <button
            type="button"
            className={step}
            aria-label={t.pro.stock.increase}
            disabled={line.quantity >= Math.min(MAX_BOXES, line.item.quantity)}
            onClick={() => actions.update(line.medicine_id, { quantity: line.quantity + 1 })}
          >
            <Plus size={18} aria-hidden="true" />
          </button>
        </div>
        <p className="text-end">
          <span className="block text-xs text-slate">{tc.line}</span>
          <span className="text-lg font-extrabold">
            <Price value={line.amount} />
          </span>
        </p>
      </div>

      {line.quantity > line.item.quantity && (
        <p role="alert" className="inline-flex items-center gap-1 text-sm font-medium text-danger">
          <TriangleAlert size={16} aria-hidden="true" />
          <Template text={tc.overStock} values={{ n: <Num value={line.item.quantity} /> }} />
        </p>
      )}

      {(needsPrice || editing) && (
        <TextField
          label={tc.price}
          inputMode="decimal"
          dir="ltr"
          autoComplete="off"
          autoFocus={editing}
          value={line.price ?? (line.list === null ? '' : String(line.list))}
          onChange={(e) => actions.update(line.medicine_id, { price: amountDraft(e.target.value) })}
          hint={<AmountEcho text={line.price ?? ''} />}
        />
      )}
      {!needsPrice && (
        <div className="flex gap-2">
          <button type="button" className={link} aria-expanded={editing} onClick={() => setEditing((v) => !v)}>
            <Tag size={16} aria-hidden="true" />
            {tc.editPrice}
          </button>
          {line.price !== null && (
            <button
              type="button"
              className={link}
              onClick={() => {
                actions.update(line.medicine_id, { price: null })
                setEditing(false)
              }}
            >
              <Undo2 size={16} aria-hidden="true" />
              {tc.resetPrice}
            </button>
          )}
        </div>
      )}
    </li>
  )
}

/** The lines, the discount on the whole ticket, and the grand total in very large type. */
export function CartView({
  sum,
  cartDiscount,
  percent,
  canEdit,
  maxDiscount,
  manager,
  actions,
}: {
  sum: Totals
  cartDiscount: string
  percent: boolean
  canEdit: boolean
  maxDiscount: number
  manager: boolean
  actions: Actions
}) {
  const { t } = useI18n()
  const tc = t.cart
  const tab = (active: boolean) => `h-11 rounded-control border px-3 text-sm font-semibold ${active ? 'border-teal bg-teal-soft text-navy' : 'border-edge bg-white text-slate'}`
  return (
    <section aria-label={tc.title} className="flex flex-col gap-3">
      <ul className="flex flex-col gap-2">
        {sum.lines.map((l) => (
          <Line key={l.medicine_id} line={l} actions={actions} />
        ))}
      </ul>

      {canEdit && (
        <div className="flex flex-col gap-2 rounded-card border border-edge bg-white p-3">
          <div className="flex flex-wrap items-end gap-2">
            <div className="min-w-40 flex-1">
              <TextField
                label={tc.discount}
                inputMode="decimal"
                dir="ltr"
                autoComplete="off"
                value={cartDiscount}
                onChange={(e) => actions.setDiscount(amountDraft(e.target.value), percent)}
                hint={percent ? undefined : <AmountEcho text={cartDiscount} />}
              />
            </div>
            <div role="group" aria-label={tc.discount} className="flex gap-1">
              <button type="button" aria-pressed={!percent} className={tab(!percent)} onClick={() => actions.setDiscount(cartDiscount, false)}>
                {tc.discountAmount}
              </button>
              <button type="button" aria-pressed={percent} className={tab(percent)} onClick={() => actions.setDiscount(cartDiscount, true)}>
                {tc.discountPercent}
              </button>
            </div>
          </div>
          {!manager && (
            <p className="text-xs text-slate">
              <Template text={tc.maxDiscount} values={{ pct: <Num value={maxDiscount / 100} options={{ style: 'percent', maximumFractionDigits: 2 }} /> }} />
            </p>
          )}
        </div>
      )}

      <div className="rounded-card bg-navy p-4 text-white" aria-live="polite">
        <p className="text-sm text-on-navy-muted">{tc.total}</p>
        <p className="font-display text-[44px] leading-tight font-extrabold text-lime">
          <Price value={sum.total} />
        </p>
        {sum.total < sum.listTotal && (
          <p className="text-sm text-on-navy-muted">
            {tc.before}{' '}
            <s>
              <Price value={sum.listTotal} />
            </s>
          </p>
        )}
      </div>
    </section>
  )
}
