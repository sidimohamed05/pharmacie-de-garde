import { Plus, X } from 'lucide-react'
import { useState } from 'react'
import { AmountEcho } from '../../components/AmountEcho'
import { Alert, Button, Form, TextField } from '../../components/Form'
import { Chip, ChipRow } from '../../components/ui/Chip'
import { saveSupplier, setSupplierOpening, setSupplierReturnHours, type PurchaseTerms, type Supplier } from '../../data'
import { useI18n } from '../../i18n/context'
import { amountDraft, parseAmount } from '../../lib/amount'
import { nouakchottToday } from '../../lib/days'
import { proErrorMessage } from '../errors'

const MAX_OTHER_PHONES = 5

/** Add or change a supplier. `onSaved` gets its id. `canSetOpening`: owner / co-owner (the opening balance). */
export function SupplierForm({
  pharmacyId,
  supplier,
  canSetOpening,
  onSaved,
}: {
  pharmacyId: string
  supplier: Supplier | null
  canSetOpening: boolean
  onSaved: (id: string) => void
}) {
  const { t } = useI18n()
  const tp = t.purchases
  const [input, setInput] = useState({
    name: supplier?.name ?? '',
    phone: supplier?.phone ?? '',
    repName: supplier?.rep_name ?? '',
    customerNo: supplier?.customer_no ?? '',
    address: supplier?.address ?? '',
    bankAccount: supplier?.bank_account ?? '',
    note: supplier?.note ?? '',
    days: String(supplier?.credit_days ?? 30),
    opening: supplier?.opening_balance ? String(supplier.opening_balance) : '',
    openingDate: supplier?.opening_date ?? nouakchottToday(),
    returnDays: supplier?.return_hours ? String(Math.ceil(supplier.return_hours / 24)) : '',
  })
  const [phones, setPhones] = useState<string[]>(supplier?.other_phones ?? [])
  const [terms, setTerms] = useState<PurchaseTerms>(supplier?.terms ?? 'cash')
  // A new supplier saved whose opening balance was then refused: the next try changes it, not adds it again.
  const [savedId, setSavedId] = useState(supplier?.id ?? null)
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<string | null>(null)
  const set = (key: keyof typeof input) => (e: { target: { value: string } }) => setInput((i) => ({ ...i, [key]: e.target.value }))

  return (
    <Form
      onSubmit={async (e) => {
        e.preventDefault()
        if (busy) return
        const days = Number(input.days)
        if (terms === 'credit' && !(Number.isInteger(days) && days >= 1 && days <= 365)) return setError(t.pro.errors.invalid_terms)
        const opening = input.opening.trim() === '' ? 0 : parseAmount(input.opening)
        if (opening === null) return setError(t.pro.errors.invalid_amount)
        const returnDays = input.returnDays.trim() === '' ? null : Number(input.returnDays)
        if (returnDays !== null && !(returnDays >= 1 && returnDays <= 90)) return setError(t.pro.errors.invalid_input)
        setBusy(true)
        setError(null)
        try {
          const id = await saveSupplier(pharmacyId, savedId, {
            name: input.name,
            phone: input.phone,
            address: input.address,
            bankAccount: input.bankAccount,
            note: input.note,
            customerNo: input.customerNo,
            repName: input.repName,
            otherPhones: phones,
            terms,
            creditDays: terms === 'credit' ? days : null,
          })
          setSavedId(id)
          const date = opening > 0 ? input.openingDate : null
          if (canSetOpening && (opening !== (supplier?.opening_balance ?? 0) || (opening > 0 && date !== supplier?.opening_date)))
            await setSupplierOpening(pharmacyId, id, opening, date)
          if (canSetOpening && input.returnDays !== (supplier?.return_hours ? String(Math.ceil(supplier.return_hours / 24)) : ''))
            await setSupplierReturnHours(pharmacyId, id, returnDays === null ? null : returnDays * 24)
          onSaved(id)
        } catch (err) {
          setError(proErrorMessage(err, t))
        }
        setBusy(false)
      }}
      className="flex flex-col gap-3"
    >
      <TextField label={tp.supplierName} required maxLength={120} dir="auto" autoComplete="off" value={input.name} onChange={set('name')} />
      <TextField label={tp.customerNo} dir="ltr" maxLength={40} autoComplete="off" value={input.customerNo} onChange={set('customerNo')} />
      <TextField label={tp.repName} dir="auto" maxLength={120} autoComplete="off" value={input.repName} onChange={set('repName')} />
      <TextField label={tp.phone} type="tel" dir="ltr" maxLength={40} autoComplete="off" value={input.phone} onChange={set('phone')} />
      {phones.map((phone, i) => (
        <div key={i} className="flex items-end gap-2">
          <div className="min-w-0 flex-1">
            <TextField
              label={tp.otherPhone}
              type="tel"
              dir="ltr"
              maxLength={40}
              autoComplete="off"
              value={phone}
              onChange={(e) => setPhones((all) => all.map((p, j) => (j === i ? e.target.value : p)))}
            />
          </div>
          <button
            type="button"
            aria-label={tp.removePhone}
            title={tp.removePhone}
            onClick={() => setPhones((all) => all.filter((_, j) => j !== i))}
            className="inline-flex size-11 shrink-0 items-center justify-center rounded-control border border-edge hover:bg-mist"
          >
            <X size={18} aria-hidden="true" />
          </button>
        </div>
      ))}
      {phones.length < MAX_OTHER_PHONES && (
        <button
          type="button"
          onClick={() => setPhones((all) => [...all, ''])}
          className="inline-flex min-h-11 items-center gap-1.5 self-start rounded-control px-2 text-sm font-bold text-teal-dark hover:bg-mist"
        >
          <Plus size={18} aria-hidden="true" />
          {tp.addPhone}
        </button>
      )}
      <TextField label={tp.address} maxLength={200} dir="auto" autoComplete="off" value={input.address} onChange={set('address')} />
      <div className="flex flex-col gap-1">
        <p className="text-sm font-medium">{tp.defaultTerms}</p>
        <ChipRow label={tp.defaultTerms}>
          {(['cash', 'credit'] as const).map((value) => (
            <Chip key={value} selected={terms === value} onClick={() => setTerms(value)}>
              {tp.termsNames[value]}
            </Chip>
          ))}
        </ChipRow>
        {terms === 'credit' && (
          <TextField
            label={tp.creditDays}
            inputMode="numeric"
            dir="ltr"
            autoComplete="off"
            value={input.days}
            onChange={(e) => setInput((i) => ({ ...i, days: amountDraft(e.target.value).replace(/\D/g, '').slice(0, 3) }))}
          />
        )}
      </div>
      {canSetOpening && (
        <fieldset className="flex flex-col gap-2 rounded-card border border-edge p-3">
          <legend className="px-1 text-sm font-bold">{tp.opening}</legend>
          <p className="text-sm text-slate">{tp.openingHint}</p>
          <TextField
            label={`${tp.amount} (${t.units.currency})`}
            inputMode="decimal"
            dir="ltr"
            autoComplete="off"
            value={input.opening}
            onChange={(e) => setInput((i) => ({ ...i, opening: amountDraft(e.target.value) }))}
            hint={<AmountEcho text={input.opening} />}
          />
          <TextField label={tp.openingDate} type="date" dir="ltr" max={nouakchottToday()} value={input.openingDate} onChange={set('openingDate')} />
        </fieldset>
      )}
      {canSetOpening && (
        <TextField
          label={t.directory.returnDays}
          inputMode="numeric"
          dir="ltr"
          autoComplete="off"
          value={input.returnDays}
          onChange={(e) => setInput((i) => ({ ...i, returnDays: amountDraft(e.target.value).replace(/\D/g, '').slice(0, 2) }))}
          hint={supplier?.directory ? t.directory.returnDaysHint : undefined}
        />
      )}
      <TextField label={tp.bankAccount} maxLength={60} dir="ltr" autoComplete="off" value={input.bankAccount} onChange={set('bankAccount')} />
      <TextField label={tp.note} maxLength={300} dir="auto" autoComplete="off" value={input.note} onChange={set('note')} />
      {error && <Alert kind="error">{error}</Alert>}
      <Button type="submit" loading={busy}>
        {tp.save}
      </Button>
    </Form>
  )
}
