import { useState } from 'react'
import { Alert, Button, Form, TextField } from '../../components/Form'
import { saveSupplier, type Supplier } from '../../data'
import { useI18n } from '../../i18n/context'
import { proErrorMessage } from '../errors'

/** Add or change a supplier. `onSaved` gets its id. */
export function SupplierForm({
  pharmacyId,
  supplier,
  onSaved,
}: {
  pharmacyId: string
  supplier: Supplier | null
  onSaved: (id: string) => void
}) {
  const { t } = useI18n()
  const tp = t.purchases
  const [input, setInput] = useState({
    name: supplier?.name ?? '',
    phone: supplier?.phone ?? '',
    address: supplier?.address ?? '',
    bankAccount: supplier?.bank_account ?? '',
    note: supplier?.note ?? '',
  })
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<string | null>(null)
  const set = (key: keyof typeof input) => (e: { target: { value: string } }) => setInput((i) => ({ ...i, [key]: e.target.value }))

  return (
    <Form
      onSubmit={async (e) => {
        e.preventDefault()
        if (busy) return
        setBusy(true)
        setError(null)
        try {
          onSaved(await saveSupplier(pharmacyId, supplier?.id ?? null, input))
        } catch (err) {
          setError(proErrorMessage(err, t))
        }
        setBusy(false)
      }}
      className="flex flex-col gap-3"
    >
      <TextField label={tp.supplierName} required maxLength={120} dir="auto" autoComplete="off" value={input.name} onChange={set('name')} />
      <TextField label={tp.phone} type="tel" dir="ltr" maxLength={30} autoComplete="off" value={input.phone} onChange={set('phone')} />
      <TextField label={tp.address} maxLength={200} dir="auto" autoComplete="off" value={input.address} onChange={set('address')} />
      <TextField label={tp.bankAccount} maxLength={60} dir="ltr" autoComplete="off" value={input.bankAccount} onChange={set('bankAccount')} />
      <TextField label={tp.note} maxLength={300} dir="auto" autoComplete="off" value={input.note} onChange={set('note')} />
      {error && <Alert kind="error">{error}</Alert>}
      <Button type="submit" loading={busy}>
        {tp.save}
      </Button>
    </Form>
  )
}
