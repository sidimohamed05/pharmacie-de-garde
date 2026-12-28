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

/** cost: purchase price of one box; null = none recorded; undefined = not read (nothing is shown). */
function Line({ line, actions, cost }: { line: PricedLine; actions: Actions; cost: number | null | undefined }) {
  const { t } = useI18n()
  const tc = t.cart
  const [editing, setEditing] = useState(false)
  const changed = line.list !== null && line.unit !== null && line.unit !== line.list
  const needsPrice = line.list === null
  const priceOpen = needsPrice || editing
  // A warning only: the sale stays allowed.
  const loss = cost != null && line.unit !== null && line.unit < cost
  const costText = cost === null ? <span className="text-slate">{tc.noCost}</span> : cost !== undefined && <Price value={cost} />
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
              <span className={`text-base font-bold ${loss ? 'text-danger' : ''}`}>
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
          {cost !== undefined && !priceOpen && (
            <p className="text-sm text-slate">
              {tc.cost} <span className="font-semibold text-navy">{costText}</span>
            </p>
          )}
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

      {priceOpen && cost !== undefined && (
        <p className="flex items-center justify-between gap-2 rounded-control border border-edge bg-mist px-3 py-2">
          <span className="font-semibold">{tc.cost}</span>
          <span className="text-lg font-extrabold">{costText}</span>
        </p>
      )}
      {priceOpen && (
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
      {loss && (
        <p role="alert" className="flex items-start gap-2 rounded-control border border-danger bg-danger/10 px-3 py-2 text-sm font-semibold text-danger">
          <TriangleAlert size={18} aria-hidden="true" className="mt-0.5 shrink-0" />
          {tc.loss}
        </p>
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

/** The lines and the grand total in very large type. */
export function CartView({ sum, actions, costs }: { sum: Totals; actions: Actions; costs?: Record<string, number> }) {
  const { t } = useI18n()
  const tc = t.cart
  return (
    <section aria-label={tc.title} className="flex flex-col gap-3">
      <ul className="flex flex-col gap-2">
        {sum.lines.map((l) => (
          <Line key={l.medicine_id} line={l} actions={actions} cost={costs && (costs[l.medicine_id] ?? null)} />
        ))}
      </ul>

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
