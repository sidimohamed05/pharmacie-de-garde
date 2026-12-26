import { useState } from 'react'
import { AmountEcho } from '../../components/AmountEcho'
import { Alert, Button, Form, TextField } from '../../components/Form'
import { Chip, ChipRow } from '../../components/ui/Chip'
import { CUSTOMER_KINDS, saveCustomer, type Customer, type CustomerKind } from '../../data'
import { useI18n } from '../../i18n/context'
import { amountDraft, parseAmount } from '../../lib/amount'
import { proErrorMessage } from '../errors'

/** Add or change a customer. */
export function CustomerForm({ pharmacyId, customer, onSaved }: { pharmacyId: string; customer: Customer | null; onSaved: () => void }) {
  const { t } = useI18n()
  const tp = t.parties
  const [name, setName] = useState(customer?.name ?? '')
  const [phone, setPhone] = useState(customer?.phone ?? '')
  const [kind, setKind] = useState<CustomerKind>(customer?.kind ?? 'person')
  const [limit, setLimit] = useState(customer?.credit_limit != null ? String(customer.credit_limit) : '')
  const [note, setNote] = useState(customer?.note ?? '')
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<string | null>(null)

  return (
    <Form
      onSubmit={async (e) => {
        e.preventDefault()
        if (busy) return
        const creditLimit = limit.trim() === '' ? null : parseAmount(limit)
        if (limit.trim() !== '' && creditLimit === null) return setError(t.pro.errors.invalid_amount)
        setBusy(true)
        setError(null)
        try {
          await saveCustomer(pharmacyId, customer?.id ?? null, { name, phone, kind, creditLimit, note })
          onSaved()
        } catch (err) {
          setError(proErrorMessage(err, t))
          setBusy(false)
        }
      }}
      className="fields-clear flex flex-col gap-3"
    >
      <TextField label={tp.name} required minLength={2} maxLength={120} autoComplete="off" value={name} onChange={(e) => setName(e.target.value)} />
      <TextField label={tp.phone} dir="ltr" inputMode="tel" maxLength={40} autoComplete="off" value={phone} onChange={(e) => setPhone(e.target.value)} />
      <div>
        <p className="mb-1.5 text-sm font-medium">{tp.kind}</p>
        <ChipRow label={tp.kind}>
          {CUSTOMER_KINDS.map((k) => (
            <Chip key={k} selected={kind === k} onClick={() => setKind(k)}>
              {tp.kinds[k]}
            </Chip>
          ))}
        </ChipRow>
      </div>
      <TextField
        label={`${tp.limit} (${t.units.currency})`}
        dir="ltr"
        inputMode="decimal"
        autoComplete="off"
        value={limit}
        onChange={(e) => setLimit(amountDraft(e.target.value))}
        hint={<AmountEcho text={limit} />}
      />
      <TextField label={tp.note} maxLength={300} autoComplete="off" value={note} onChange={(e) => setNote(e.target.value)} />
      {error && <Alert kind="error">{error}</Alert>}
      <Button type="submit" loading={busy}>
        {tp.save}
      </Button>
    </Form>
  )
}
