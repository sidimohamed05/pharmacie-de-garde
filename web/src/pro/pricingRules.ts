import { useEffect, useState } from 'react'
import { getPricingRules } from '../data'
import { DEFAULT_RULES, type PricingRules } from './bgte/rule'

/*
 * The margin rule in force for a pharmacy (046), read once and kept: the price forms use it at every keystroke.
 * Until the answer arrives (or if it fails) the default rule of the app is used: the server is the source of truth for
 * what is saved, this only fills the form.
 */
const cache = new Map<string, Promise<PricingRules>>()

export function loadPricingRules(pharmacyId: string | null): Promise<PricingRules> {
  const key = pharmacyId ?? ''
  let p = cache.get(key)
  if (!p) {
    p = getPricingRules(pharmacyId).catch(() => DEFAULT_RULES)
    cache.set(key, p)
  }
  return p
}

/** Forget the cache (after the owner or the supervisor changed the rates). */
export function resetPricingRules(): void {
  cache.clear()
}

export function usePricingRules(pharmacyId: string | null | undefined): PricingRules {
  const [rules, setRules] = useState<PricingRules>(DEFAULT_RULES)
  useEffect(() => {
    let live = true
    void loadPricingRules(pharmacyId ?? null).then((r) => live && setRules(r))
    return () => {
      live = false
    }
  }, [pharmacyId])
  return rules
}
