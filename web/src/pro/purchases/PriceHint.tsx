import { History } from 'lucide-react'
import { Money } from '../../components/Numbers'
import type { PriceMemory } from '../../data'
import { useI18n } from '../../i18n/context'

/** The last price paid for this medicine: at the chosen supplier, else at whoever sold it last. */
export function PriceHint({ memory, onUse }: { memory: PriceMemory | undefined; onUse: (unitCost: number) => void }) {
  const { t } = useI18n()
  if (!memory) return null
  const price = memory.same?.unit_cost ?? memory.last.unit_cost
  return (
    <p className="flex flex-wrap items-center gap-x-1.5 gap-y-1 text-xs font-medium text-slate">
      <History size={14} aria-hidden="true" className="shrink-0" />
      <span>
        {memory.same ? (
          t.parties.price.same
        ) : (
          <>
            {t.parties.price.other} <bdi>{memory.last.supplier}</bdi>
          </>
        )}
        {': '}
        <span className="font-bold text-navy">
          <Money value={price} />
        </span>
      </span>
      <button
        type="button"
        onClick={() => onUse(price)}
        aria-label={`${t.parties.price.use} (${price})`}
        className="min-h-8 rounded-control border border-edge bg-white px-2 font-bold text-teal-dark hover:bg-mist"
      >
        {t.parties.price.use}
      </button>
    </p>
  )
}
