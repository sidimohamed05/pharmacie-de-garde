import { useMemo } from 'react'
import { useSearchParams } from 'react-router'
import type { Pharmacy, PharmacyStatus } from '../data'
import { isQuartier, QUARTIERS, type Quartier } from '../lib/quartiers'

/*
 * Filters of the pharmacy lists (home and map). They live in the address, so a reload, the
 * back button or a shared link keeps them:
 *   ?q=ksar    moughataa (keys of lib/quartiers.ts; anything else is ignored)
 *   ?all=1     closed pharmacies too (absent = open now only)
 *   ?duty=1    on duty today only
 */
export type PharmacyFilters = { quartier: Quartier | null; openOnly: boolean; onDuty: boolean }
type Key = 'q' | 'all' | 'duty'

export function usePharmacyFilters(pharmacies: Pharmacy[] | null, statuses: Map<string, PharmacyStatus>) {
  const [params, setParams] = useSearchParams()
  const q = params.get('q')
  const quartier = isQuartier(q) ? q : null
  const openOnly = params.get('all') !== '1'
  const duty = params.get('duty') === '1'

  /** Moughataas that have a pharmacy (plus the chosen one), in the usual order. */
  const quartiers = useMemo(
    () => QUARTIERS.filter((k) => k === quartier || pharmacies?.some((p) => p.quartier === k)),
    [pharmacies, quartier],
  )
  // No duty recorded today: the filter would always answer "nothing", so it is neither shown nor applied.
  // The database only says "on duty today", never "24 hours": the label says the same.
  const hasDuty = useMemo(() => pharmacies?.some((p) => statuses.get(p.id)?.on_duty_today) ?? false, [pharmacies, statuses])

  const set = (changes: Partial<Record<Key, string | null>>) =>
    setParams(
      (prev) => {
        for (const [key, value] of Object.entries(changes)) {
          if (value) prev.set(key, value)
          else prev.delete(key)
        }
        return prev
      },
      { replace: true, preventScrollReset: true },
    )

  return {
    quartier,
    openOnly,
    onDuty: duty && hasDuty,
    quartiers,
    hasDuty,
    set,
  }
}

/** Moughataa and duty. Open or closed is left to the screen (it also shows the number of open ones). */
export function matchesPlaceAndDuty(filters: Pick<PharmacyFilters, 'quartier' | 'onDuty'>, pharmacy: Pharmacy, onDuty: boolean): boolean {
  return (!filters.quartier || pharmacy.quartier === filters.quartier) && (!filters.onDuty || onDuty)
}
