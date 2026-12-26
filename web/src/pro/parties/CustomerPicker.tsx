import { Check, Search, TriangleAlert, UserPlus } from 'lucide-react'
import { useEffect, useState } from 'react'
import { Alert, Button } from '../../components/Form'
import { Money, Phone } from '../../components/Numbers'
import { getCustomers, saveCustomer, type Customer } from '../../data'
import { useI18n } from '../../i18n/context'
import { fold } from '../../lib/search'
import { proErrorMessage } from '../errors'

const MAX_SHOWN = 6

/**
 * Who the credit goes to: search by name or phone, or add the name typed. `amount` is the credit part of this sale,
 * to say what the customer will owe and warn past his limit (a warning only).
 */
export function CustomerPicker({
  pharmacyId,
  value,
  amount,
  onChange,
}: {
  pharmacyId: string
  value: string | null
  amount: number
  onChange: (customerId: string | null) => void
}) {
  const { t } = useI18n()
  const tc = t.parties.credit
  const [customers, setCustomers] = useState<Customer[] | null>(null)
  const [query, setQuery] = useState('')
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<string | null>(null)

  useEffect(() => {
    let live = true
    getCustomers(pharmacyId)
      .then((list) => live && setCustomers(list))
      .catch((e) => live && setError(proErrorMessage(e, t)))
    return () => {
      live = false
    }
  }, [pharmacyId, t])

  const chosen = customers?.find((c) => c.id === value)
  const needle = fold(query.trim())
  const matches = (customers ?? []).filter((c) => !c.archived && (!needle || fold(`${c.name} ${c.phone ?? ''}`).includes(needle)))
  const exact = matches.some((c) => fold(c.name) === needle)

  const add = async () => {
    setBusy(true)
    setError(null)
    try {
      const id = await saveCustomer(pharmacyId, null, { name: query.trim(), phone: '', kind: 'person', creditLimit: null, note: '' })
      setCustomers(await getCustomers(pharmacyId))
      setQuery('')
      onChange(id)
    } catch (e) {
      setError(proErrorMessage(e, t))
    }
    setBusy(false)
  }

  if (chosen) {
    const after = Math.round((chosen.balance + amount) * 100) / 100
    const over = chosen.credit_limit !== null && after > chosen.credit_limit
    return (
      <div className="flex flex-col gap-2 rounded-control border-2 border-teal bg-white p-3">
        <div className="flex items-start justify-between gap-2">
          <p className="inline-flex min-w-0 items-center gap-2 font-bold">
            <Check size={18} aria-hidden="true" className="shrink-0 text-teal-dark" />
            <bdi className="break-words">{chosen.name}</bdi>
          </p>
          <button type="button" onClick={() => onChange(null)} className="min-h-10 shrink-0 text-sm font-semibold text-teal-dark underline">
            {tc.change}
          </button>
        </div>
        <p className="flex justify-between gap-2 text-sm">
          <span>{tc.debtNow}</span>
          <Money value={chosen.balance} />
        </p>
        <p className="flex justify-between gap-2 font-bold">
          <span>{tc.debtAfter}</span>
          <Money value={after} />
        </p>
        {over && (
          <p role="alert" className="flex items-start gap-2 rounded-control bg-warn-soft p-2 text-sm font-semibold">
            <TriangleAlert size={18} aria-hidden="true" className="mt-0.5 shrink-0 text-warn-ink" />
            <span>
              {tc.over} (<Money value={chosen.credit_limit!} />)
            </span>
          </p>
        )}
      </div>
    )
  }

  return (
    <div className="flex flex-col gap-2">
      <div className="relative">
        <Search size={18} aria-hidden="true" className="pointer-events-none absolute inset-y-0 start-3 my-auto text-teal-dark" />
        <input
          type="search"
          value={query}
          onChange={(e) => setQuery(e.target.value)}
          // Enter must not submit the sale.
          onKeyDown={(e) => e.key === 'Enter' && e.preventDefault()}
          placeholder={tc.choose}
          aria-label={tc.choose}
          className="search-prominent h-12 w-full rounded-control border-2 border-teal bg-white ps-10 pe-3 text-navy placeholder:text-slate"
        />
      </div>
      {customers && (
        <ul className="flex flex-col gap-1">
          {matches.slice(0, MAX_SHOWN).map((c) => (
            <li key={c.id}>
              <button
                type="button"
                onClick={() => onChange(c.id)}
                className="flex min-h-11 w-full items-center justify-between gap-3 rounded-control border border-edge bg-white px-3 py-1.5 text-start hover:bg-mist"
              >
                <span className="min-w-0">
                  <bdi className="block truncate font-semibold">{c.name}</bdi>
                  {c.phone && (
                    <span className="text-xs text-slate">
                      <Phone value={c.phone} />
                    </span>
                  )}
                </span>
                <span className="shrink-0 text-sm">
                  <Money value={c.balance} />
                </span>
              </button>
            </li>
          ))}
        </ul>
      )}
      {customers && needle.length >= 2 && !exact && (
        <Button type="button" variant="secondary" loading={busy} onClick={() => void add()}>
          <UserPlus size={18} aria-hidden="true" />
          {tc.quickAdd}
        </Button>
      )}
      {error && <Alert kind="error">{error}</Alert>}
    </div>
  )
}
