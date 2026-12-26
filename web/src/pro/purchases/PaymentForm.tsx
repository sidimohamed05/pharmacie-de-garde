import { useState } from 'react'
import { AmountEcho } from '../../components/AmountEcho'
import { Alert, Button, Form, TextField } from '../../components/Form'
import { Price } from '../../components/Numbers'
import { paySupplier } from '../../data'
import { useI18n } from '../../i18n/context'
import { amountDraft, parseAmount } from '../../lib/amount'
import { proErrorMessage } from '../errors'
import { useMethods } from '../sales/methods'
import { MethodChoice } from './MethodChoice'

/** All or part of what is owed, with one of the payment methods. `invoiceId` null: the supplier's oldest due first. */
export function PaymentForm({
  pharmacyId,
  supplierId,
  invoiceId = null,
  due,
  onPaid,
}: {
  pharmacyId: string
  supplierId: string
  invoiceId?: string | null
  due: number
  onPaid: () => void
}) {
  const { t } = useI18n()
  const tp = t.purchases
  const { methods, name } = useMethods(pharmacyId)
  // One key per form: a payment sent twice (slow network) is recorded once.
  const [key] = useState(() => crypto.randomUUID())
  const [amount, setAmount] = useState(String(due))
  const [method, setMethod] = useState('cash')
  const [reference, setReference] = useState('')
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<string | null>(null)
  const value = parseAmount(amount)
  const valid = value !== null && value > 0 && value <= due

  return (
    <Form
      onSubmit={async (e) => {
        e.preventDefault()
        if (!valid || busy) return
        setBusy(true)
        setError(null)
        try {
          await paySupplier(pharmacyId, { key, supplierId, invoiceId, amount: value, method, reference })
          onPaid()
        } catch (err) {
          setError(proErrorMessage(err, t))
          setBusy(false)
        }
      }}
      className="flex flex-col gap-3"
    >
      <p className="font-bold">
        {tp.owed}: <Price value={due} />
      </p>
      <TextField
        label={`${tp.amount} (${t.units.currency})`}
        inputMode="decimal"
        dir="ltr"
        required
        autoComplete="off"
        value={amount}
        onChange={(e) => setAmount(amountDraft(e.target.value))}
        hint={
          <>
            <AmountEcho text={amount} />
            {value !== null && value > due && <span className="font-medium text-danger">{t.pro.errors.amount_too_high}</span>}
          </>
        }
      />
      <MethodChoice methods={methods} name={name} value={method} onChange={setMethod} />
      {method !== 'cash' && (
        <TextField label={tp.reference} dir="ltr" maxLength={60} autoComplete="off" value={reference} onChange={(e) => setReference(e.target.value)} />
      )}
      {method === 'cash' && <p className="text-sm text-slate">{tp.cashNote}</p>}
      {error && <Alert kind="error">{error}</Alert>}
      <Button type="submit" loading={busy} disabled={!valid}>
        {tp.recordPayment}
      </Button>
    </Form>
  )
}
