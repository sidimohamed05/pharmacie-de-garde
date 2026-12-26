import { BadgeCheck, Banknote, Clock, Undo2, TriangleAlert } from 'lucide-react'
import { useState } from 'react'
import { Alert, Button, Form, TextField } from '../../components/Form'
import { DateText, Money, Num } from '../../components/Numbers'
import { BottomSheet } from '../../components/ui/BottomSheet'
import { returnPurchase, type Purchase, type PurchaseRights } from '../../data'
import { nouakchottToday } from '../../lib/days'
import { useI18n } from '../../i18n/context'
import { proErrorMessage } from '../errors'
import { useMethods } from '../sales/methods'
import { InvoicePhotos } from './InvoicePhotos'
import { MethodChoice } from './MethodChoice'
import { PaymentForm } from './PaymentForm'

const card = 'flex flex-col gap-3 rounded-card border border-edge bg-white p-4'

/** Status of an invoice: a word and an icon, never the colour alone. */
export function InvoiceStatus({ status }: { status: Purchase['status'] }) {
  const { t } = useI18n()
  const approved = status === 'approved'
  const Icon = approved ? BadgeCheck : Clock
  return (
    <span className={`inline-flex items-center gap-1 rounded-control px-2 py-0.5 text-xs font-bold ${approved ? 'bg-teal-soft text-teal-dark' : 'bg-warn-soft text-warn-ink'}`}>
      <Icon size={14} aria-hidden="true" />
      {t.purchases.status[status]}
    </span>
  )
}

/** An approved invoice (never changed: a return corrects it), or a draft for who only reads. */
export function InvoiceView({
  pharmacyId,
  purchase,
  rights,
  onChanged,
}: {
  pharmacyId: string
  purchase: Purchase
  rights: PurchaseRights
  onChanged: () => void
}) {
  const { t } = useI18n()
  const tp = t.purchases
  const { name } = useMethods(pharmacyId)
  const [sheet, setSheet] = useState<'pay' | 'return' | null>(null)
  const money = purchase.total !== null
  const due = purchase.outstanding ?? 0
  const returnable = purchase.lines.some((l) => l.quantity > l.returned)
  const canManage = rights.can_manage && rights.can_write && purchase.status === 'approved'

  return (
    <>
      <section className={card}>
        <div className="flex flex-wrap items-center justify-between gap-2">
          <h2 className="text-lg font-bold">
            <bdi>{purchase.supplier}</bdi>
          </h2>
          <InvoiceStatus status={purchase.status} />
        </div>
        <dl className="grid grid-cols-2 gap-2 text-sm">
          <dt className="text-slate">{tp.ref}</dt>
          <dd>
            <bdi dir="ltr">{purchase.ref}</bdi>
          </dd>
          {purchase.reference && (
            <>
              <dt className="text-slate">{tp.reference2}</dt>
              <dd>
                <bdi dir="ltr">{purchase.reference}</bdi>
              </dd>
            </>
          )}
          <dt className="text-slate">{tp.date}</dt>
          <dd>
            <DateText day={purchase.date} />
          </dd>
          <dt className="text-slate">{tp.terms}</dt>
          <dd>{tp.termsNames[purchase.terms]}</dd>
          {purchase.status === 'approved' && purchase.return_until && (
            <>
              <dt className="text-slate">{tp.returnUntil}</dt>
              <dd>
                <DateText day={purchase.return_until} />
              </dd>
            </>
          )}
          {purchase.due_date && (
            <>
              <dt className="text-slate">{tp.dueDate}</dt>
              <dd>
                <DateText day={purchase.due_date} />
              </dd>
            </>
          )}
          <dt className="text-slate">{tp.enteredOn}</dt>
          <dd>
            <DateText day={purchase.created_at.slice(0, 10)} />
          </dd>
          {purchase.created_by && (
            <>
              <dt className="text-slate">{tp.createdBy}</dt>
              <dd>
                <bdi>{purchase.created_by}</bdi>
              </dd>
            </>
          )}
          {purchase.approved_by && (
            <>
              <dt className="text-slate">{tp.approvedBy}</dt>
              <dd>
                <bdi>{purchase.approved_by}</bdi>
              </dd>
            </>
          )}
        </dl>
        {purchase.in_opening && (
          <p className="flex items-start gap-2 rounded-control bg-warn-soft p-2 text-sm font-semibold">
            <TriangleAlert size={16} aria-hidden="true" className="mt-0.5 shrink-0 text-warn-ink" />
            {tp.inOpening}
          </p>
        )}
        {purchase.note && (
          <p className="rounded-control bg-mist p-2 text-sm">
            <bdi>{purchase.note}</bdi>
          </p>
        )}
      </section>

      {money && (
        <section aria-label={tp.summary} className="flex flex-col gap-2 rounded-card bg-navy p-4 text-white">
          {!!purchase.discount && (
            <p className="flex justify-between gap-2 text-on-navy">
              <span>{tp.discount}</span>
              <Money value={purchase.discount} />
            </p>
          )}
          <p className="flex justify-between gap-2 font-display text-2xl font-extrabold">
            <span>{tp.total}</span>
            <Money value={purchase.total!} />
          </p>
          {purchase.status === 'approved' && (
            <p className="flex justify-between gap-2 font-bold text-lime">
              <span>{due > 0 ? tp.owed : tp.paidUp}</span>
              {due > 0 && <Money value={due} />}
            </p>
          )}
        </section>
      )}

      {canManage && (due > 0 || returnable) && (
        <div className="flex flex-wrap gap-2">
          {due > 0 && (
            <Button type="button" onClick={() => setSheet('pay')}>
              <Banknote size={18} aria-hidden="true" />
              {tp.pay}
            </Button>
          )}
          {returnable && (
            <Button type="button" variant="secondary" onClick={() => setSheet('return')}>
              <Undo2 size={18} aria-hidden="true" />
              {tp.returnGoods}
            </Button>
          )}
        </div>
      )}

      <section aria-label={tp.linesTitle} className="mb-2 flex flex-col gap-2">
        <ul className="flex flex-col gap-2">
          {purchase.lines.map((l) => (
            <li key={l.id} className="flex items-start justify-between gap-3 rounded-card border border-edge bg-white p-3">
              <span className="flex min-w-0 flex-col gap-0.5">
                <bdi className="font-bold break-words">{l.name}</bdi>
                <span className="text-sm text-slate">
                  × <Num value={l.quantity} />
                  {!!l.free_quantity && (
                    <>
                      {' ('}
                      {tp.colFree}: <Num value={l.free_quantity} />
                      {')'}
                    </>
                  )}
                  {!!l.public_price && (
                    <>
                      {' · '}
                      <abbr title={tp.publicPrice} className="no-underline">
                        PVP
                      </abbr>
                      : <Money value={l.public_price} />
                    </>
                  )}
                  {l.sale_price !== null && (
                    <>
                      {' · '}
                      {tp.sellUnit}: <Money value={l.sale_price} />
                    </>
                  )}
                </span>
                {l.discount_kind && l.discount_value !== null && l.gross_total !== null && (
                  <span className="text-sm text-slate">
                    <Money value={l.gross_total} /> · {tp.lineDiscount}:{' '}
                    {l.discount_kind === 'percent' ? <bdi dir="ltr">{l.discount_value}%</bdi> : <Money value={l.discount_value} />}
                  </span>
                )}
                {!!l.free_quantity && l.net_total !== null && (
                  <span className="text-sm text-slate">
                    {tp.boxCost}: <Money value={Math.round((l.net_total / l.quantity) * 100) / 100} />
                  </span>
                )}
                {l.supplier_code && (
                  <span className="text-sm text-slate">
                    {tp.supplierCode}: <bdi dir="ltr">{l.supplier_code}</bdi>
                  </span>
                )}
                {(l.batch_no || l.expires_on) && (
                  <span className="text-sm text-slate">
                    {l.batch_no && <bdi dir="ltr">{l.batch_no}</bdi>}
                    {l.batch_no && l.expires_on && ' · '}
                    {l.expires_on && <DateText day={l.expires_on} />}
                  </span>
                )}
                {l.returned > 0 && (
                  <span className="inline-flex items-center gap-1 text-sm font-semibold text-warn-ink">
                    <Undo2 size={14} aria-hidden="true" />
                    {tp.returned}: <Num value={l.returned} />
                  </span>
                )}
              </span>
              {l.cost_total !== null && (
                <span className="shrink-0 font-extrabold">
                  <Money value={l.cost_total} />
                </span>
              )}
            </li>
          ))}
        </ul>
      </section>

      {(rights.sees_money || rights.can_approve) && (
        <InvoicePhotos
          pharmacyId={pharmacyId}
          invoiceId={purchase.id}
          exists
          canAdd={rights.can_write && rights.can_approve}
          canRemove={rights.can_write && (rights.can_manage || (rights.can_approve && purchase.status === 'draft'))}
        />
      )}

      {purchase.payments.length > 0 && (
        <section className={card}>
          <h2 className="font-bold">{tp.payments}</h2>
          <ul className="divide-y divide-edge">
            {purchase.payments.map((p, i) => (
              <li key={i} className="flex items-start justify-between gap-3 py-2 text-sm">
                <span>
                  <DateText day={p.day} /> · {name(p.method)}
                  {p.reference && (
                    <>
                      {' · '}
                      <bdi dir="ltr">{p.reference}</bdi>
                    </>
                  )}
                  {p.by && (
                    <span className="block text-slate">
                      <bdi>{p.by}</bdi>
                    </span>
                  )}
                </span>
                <span className="shrink-0 font-bold">
                  <Money value={p.amount} />
                </span>
              </li>
            ))}
          </ul>
        </section>
      )}

      {purchase.returns.length > 0 && (
        <section className={`${card} mb-4`}>
          <h2 className="font-bold">{tp.returns}</h2>
          <ul className="divide-y divide-edge">
            {purchase.returns.map((r, i) => (
              <li key={i} className="flex flex-col gap-0.5 py-2 text-sm">
                <p className="flex justify-between gap-3">
                  <span>
                    <DateText day={r.day} /> · × <Num value={r.boxes} />
                  </span>
                  <span className="font-bold">
                    <Money value={r.total} />
                  </span>
                </p>
                {r.debt_reduction > 0 && (
                  <p className="text-slate">
                    {tp.debtReduced}: <Money value={r.debt_reduction} />
                  </p>
                )}
                {r.refund_amount > 0 && (
                  <p className="text-slate">
                    {tp.refunded}: <Money value={r.refund_amount} /> · {name(r.refund_method ?? 'cash')}
                  </p>
                )}
                {r.note && (
                  <p>
                    <bdi>{r.note}</bdi>
                  </p>
                )}
              </li>
            ))}
          </ul>
        </section>
      )}

      <BottomSheet open={sheet === 'pay'} onClose={() => setSheet(null)} title={tp.pay}>
        {sheet === 'pay' && (
          <PaymentForm
            pharmacyId={pharmacyId}
            supplierId={purchase.supplier_id}
            invoiceId={purchase.id}
            due={due}
            onPaid={() => {
              setSheet(null)
              onChanged()
            }}
          />
        )}
      </BottomSheet>
      <BottomSheet open={sheet === 'return'} onClose={() => setSheet(null)} title={tp.returnGoods}>
        {sheet === 'return' && (
          <ReturnForm
            pharmacyId={pharmacyId}
            purchase={purchase}
            onDone={() => {
              setSheet(null)
              onChanged()
            }}
          />
        )}
      </BottomSheet>
    </>
  )
}

function ReturnForm({ pharmacyId, purchase, onDone }: { pharmacyId: string; purchase: Purchase; onDone: () => void }) {
  const { t } = useI18n()
  const tp = t.purchases
  const { methods, name } = useMethods(pharmacyId)
  const [key] = useState(() => crypto.randomUUID())
  const [quantities, setQuantities] = useState<Record<string, string>>({})
  const [method, setMethod] = useState('cash')
  const [note, setNote] = useState('')
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<string | null>(null)

  const chosen = purchase.lines
    .map((l) => ({ line: l, quantity: Number(quantities[l.id] ?? 0), left: l.quantity - l.returned }))
    .filter((x) => x.quantity > 0)
  const valid = chosen.length > 0 && chosen.every((x) => Number.isInteger(x.quantity) && x.quantity <= x.left)
  // An estimate (the server rounds to the cent): what the returned boxes really cost.
  const total = valid ? Math.round(chosen.reduce((sum, x) => sum + ((x.line.net_total ?? 0) * x.quantity) / x.line.quantity, 0) * 100) / 100 : 0
  const refund = Math.max(0, Math.round((total - (purchase.outstanding ?? 0)) * 100) / 100)

  return (
    <Form
      onSubmit={async (e) => {
        e.preventDefault()
        if (!valid || busy) return
        setBusy(true)
        setError(null)
        try {
          await returnPurchase(pharmacyId, {
            key,
            invoiceId: purchase.id,
            lines: chosen.map((x) => ({ line_id: x.line.id, quantity: x.quantity })),
            refundMethod: method,
            note,
          })
          onDone()
        } catch (err) {
          const id = Number((err as { details?: string | null }).details)
          const line = purchase.lines[id - 1]
          setError(`${line ? `${line.name}: ` : ''}${proErrorMessage(err, t)}`)
          setBusy(false)
        }
      }}
      className="flex flex-col gap-3"
    >
      <p className="text-sm text-slate">{tp.returnText}</p>
      {purchase.return_until && nouakchottToday() > purchase.return_until && (
        <p role="alert" className="flex items-start gap-2 rounded-control bg-warn-soft p-2 text-sm font-semibold">
          <TriangleAlert size={16} aria-hidden="true" className="mt-0.5 shrink-0 text-warn-ink" />
          <span>
            {tp.returnLate} <DateText day={purchase.return_until} />
          </span>
        </p>
      )}
      <ul className="flex flex-col gap-2">
        {purchase.lines
          .filter((l) => l.quantity > l.returned)
          .map((l) => (
            <li key={l.id} className="flex items-center justify-between gap-3">
              <label htmlFor={`return-${l.id}`} className="min-w-0 text-sm">
                <bdi className="block font-semibold break-words">{l.name}</bdi>
                <span className="text-slate">
                  {tp.upTo} <Num value={l.quantity - l.returned} />
                </span>
              </label>
              <input
                id={`return-${l.id}`}
                inputMode="numeric"
                dir="ltr"
                autoComplete="off"
                placeholder="0"
                value={quantities[l.id] ?? ''}
                aria-invalid={Number(quantities[l.id] ?? 0) > l.quantity - l.returned || undefined}
                onChange={(e) => setQuantities((q) => ({ ...q, [l.id]: e.target.value.replace(/\D/g, '').slice(0, 6) }))}
                className="h-11 w-24 shrink-0 rounded-control border border-edge bg-white px-3 text-center aria-invalid:border-danger"
              />
            </li>
          ))}
      </ul>
      {valid && (
        <p className="rounded-control bg-mist p-2 font-bold">
          {tp.returnValue}: <Money value={total} />
          {refund > 0 && (
            <span className="block font-medium">
              {tp.toReceive}: <Money value={refund} />
            </span>
          )}
        </p>
      )}
      {refund > 0 && <MethodChoice methods={methods} name={name} value={method} onChange={setMethod} />}
      <TextField label={tp.note} maxLength={300} dir="auto" value={note} onChange={(e) => setNote(e.target.value)} />
      {error && <Alert kind="error">{error}</Alert>}
      <Button type="submit" loading={busy} disabled={!valid}>
        {tp.confirmReturn}
      </Button>
    </Form>
  )
}
