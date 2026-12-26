import { useState } from 'react'
import { AmountEcho } from '../../components/AmountEcho'
import { Alert, Button, Form, TextField } from '../../components/Form'
import { useI18n } from '../../i18n/context'
import { amountDraft, parseAmount } from '../../lib/amount'
import { nouakchottToday } from '../../lib/days'
import { proErrorMessage } from '../errors'

/** What was owed between the pharmacy and the party on a date. 0 is an answer too. */
export function OpeningForm({
  hint,
  amount,
  date,
  onSave,
}: {
  hint: string
  amount: number | null
  date: string | null
  onSave: (amount: number, date: string) => Promise<void>
}) {
  const { t } = useI18n()
  const tp = t.parties
  const [value, setValue] = useState(amount === null ? '' : String(amount))
  const [day, setDay] = useState(date ?? nouakchottToday())
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<string | null>(null)

  return (
    <Form
      onSubmit={async (e) => {
        e.preventDefault()
        if (busy) return
        const parsed = parseAmount(value)
        if (parsed === null) return setError(t.pro.errors.invalid_amount)
        setBusy(true)
        setError(null)
        try {
          await onSave(parsed, day)
        } catch (err) {
          setError(proErrorMessage(err, t))
          setBusy(false)
        }
      }}
      className="fields-clear flex flex-col gap-3"
    >
      <p className="text-sm text-slate">{hint}</p>
      <TextField
        label={`${tp.opening} (${t.units.currency})`}
        dir="ltr"
        inputMode="decimal"
        required
        autoComplete="off"
        value={value}
        onChange={(e) => setValue(amountDraft(e.target.value))}
        hint={<AmountEcho text={value} />}
      />
      <TextField label={tp.openingDate} type="date" required max={nouakchottToday()} value={day} onChange={(e) => setDay(e.target.value)} />
      {error && <Alert kind="error">{error}</Alert>}
      <Button type="submit" loading={busy}>
        {tp.save}
      </Button>
    </Form>
  )
}
