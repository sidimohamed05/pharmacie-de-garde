import { Check } from 'lucide-react'
import type { SalePaymentMethod } from '../../data'
import { useI18n } from '../../i18n/context'
import { methodTone } from '../sales/methods'

/**
 * The five ways money can move. Every one is offered for a supplier, also those the pharmacy does not accept from
 * its customers.
 */
export function MethodChoice({
  methods,
  name,
  value,
  onChange,
}: {
  methods: SalePaymentMethod[]
  name: (code: string) => string
  value: string
  onChange: (code: string) => void
}) {
  const { t } = useI18n()
  // « Credit » is a way of selling, never of paying.
  const codes = methods.length > 0 ? methods.map((m) => m.code).filter((c) => c !== 'credit') : ['cash']
  return (
    <fieldset>
      <legend className="mb-1.5 text-sm font-medium">{t.purchases.method}</legend>
      <div className="flex flex-wrap gap-2">
        {codes.map((code) => (
          <button
            key={code}
            type="button"
            aria-pressed={value === code}
            onClick={() => onChange(code)}
            className={`inline-flex min-h-11 items-center gap-1.5 rounded-control border-2 px-3 text-sm font-bold ${methodTone(code)} ${value === code ? 'border-navy' : 'border-transparent'}`}
          >
            {value === code && <Check size={16} aria-hidden="true" />}
            {name(code)}
          </button>
        ))}
      </div>
    </fieldset>
  )
}
