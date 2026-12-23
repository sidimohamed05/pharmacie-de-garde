import { useEffect, useState } from 'react'
import { getPharmacyStats } from '../data'
import { addDays, nouakchottToday } from '../lib/days'
import { soldRankOf } from '../lib/suggest'

const DAYS = 90
const EMPTY: ReadonlyMap<string, number> = new Map()

/**
 * What this pharmacy sells most (last 90 days, top 10 by boxes): medicine id → rank, for the
 * suggestions. Statistics are the owner's: for an employee, or without a connection, it stays empty
 * and the suggestions simply have no « best sellers » group.
 */
export function useBestSellers(pharmacyId: string): ReadonlyMap<string, number> {
  const [ranks, setRanks] = useState<{ pharmacyId: string; map: ReadonlyMap<string, number> } | null>(null)

  useEffect(() => {
    let active = true
    const today = nouakchottToday()
    getPharmacyStats(pharmacyId, addDays(today, -(DAYS - 1)), today).then(
      (stats) => active && setRanks({ pharmacyId, map: soldRankOf(stats.top_by_boxes.map((m) => m.medicine_id)) }),
      () => undefined, // logged by the data layer; no ranking is not an error for the user
    )
    return () => {
      active = false
    }
  }, [pharmacyId])

  return ranks?.pharmacyId === pharmacyId ? ranks.map : EMPTY
}
