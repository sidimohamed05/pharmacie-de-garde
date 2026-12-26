import { useEffect, useState } from 'react'
import { TextField } from '../../components/Form'
import { Chip, ChipRow } from '../../components/ui/Chip'
import { getSuppliers, type PurchaseTerms, type Supplier } from '../../data'
import { useI18n } from '../../i18n/context'
import { addDays, nouakchottToday } from '../../lib/days'
import { useMethods } from '../sales/methods'
import { MethodChoice } from './MethodChoice'
import type { SupplierChoice } from './stockPurchase'

/** The optional supplier of « add to stock »: choosing one fills its terms, due date, our number there and its rep. */
export function SupplierFields({ pharmacyId, value, onChange }: { pharmacyId: string; value: SupplierChoice | null; onChange: (choice: SupplierChoice | null) => void }) {
  const { t } = useI18n()
  const tp = t.purchases
  const [suppliers, setSuppliers] = useState<Supplier[]>([])
  const { methods, name } = useMethods(pharmacyId)
  useEffect(() => {
    let active = true
    getSuppliers(pharmacyId)
      .then((list) => active && setSuppliers(list.filter((s) => !s.archived)))
      .catch(() => undefined)
    return () => {
      active = false
    }
  }, [pharmacyId])

  if (suppliers.length === 0) return null
  const chosen = suppliers.find((s) => s.id === value?.supplierId)
  const dueAfter = (days: number | null) => addDays(nouakchottToday(), days ?? 30)
  const choose = (id: string) => {
    const s = suppliers.find((x) => x.id === id)
    if (!s) return onChange(null)
    onChange({ supplierId: s.id, terms: s.terms, dueDate: s.terms === 'credit' ? dueAfter(s.credit_days) : '', method: 'cash' })
  }
  const setTerms = (terms: PurchaseTerms) => value && onChange({ ...value, terms, dueDate: terms === 'credit' ? value.dueDate || dueAfter(chosen?.credit_days ?? null) : '' })

  return (
    <fieldset className="flex flex-col gap-3 rounded-card border border-edge bg-mist p-3">
      <label className="flex flex-col gap-1.5 text-sm font-medium">
        {t.parties.addItem.supplier}
        <select
          value={value?.supplierId ?? ''}
          onChange={(e) => choose(e.target.value)}
          className="h-11 w-full rounded-control border border-edge bg-white px-3 text-base font-normal text-navy focus-visible:border-navy focus-visible:outline-2 focus-visible:outline-offset-0 focus-visible:outline-navy"
        >
          <option value="">{t.parties.addItem.noSupplier}</option>
          {suppliers.map((s) => (
            <option key={s.id} value={s.id}>
              {s.name}
            </option>
          ))}
        </select>
      </label>
      <p className="text-sm text-slate">{t.parties.addItem.hint}</p>
      {value && chosen && (
        <>
          {(chosen.customer_no || chosen.rep_name) && (
            <p className="flex flex-wrap gap-x-3 text-sm text-slate">
              {chosen.customer_no && (
                <span>
                  {tp.customerNo}: <bdi dir="ltr">{chosen.customer_no}</bdi>
                </span>
              )}
              {chosen.rep_name && (
                <span>
                  {tp.repName}: <bdi>{chosen.rep_name}</bdi>
                </span>
              )}
            </p>
          )}
          <ChipRow label={tp.terms}>
            {(['cash', 'credit'] as const).map((terms) => (
              <Chip key={terms} selected={value.terms === terms} onClick={() => setTerms(terms)}>
                {tp.termsNames[terms]}
              </Chip>
            ))}
          </ChipRow>
          {value.terms === 'credit' ? (
            <TextField label={tp.dueDate} type="date" dir="ltr" required min={nouakchottToday()} value={value.dueDate} onChange={(e) => onChange({ ...value, dueDate: e.target.value })} />
          ) : (
            <MethodChoice methods={methods} name={name} value={value.method} onChange={(method) => onChange({ ...value, method })} />
          )}
        </>
      )}
    </fieldset>
  )
}
