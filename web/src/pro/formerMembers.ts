import { useEffect, useState } from 'react'
import { getFormerMembers, type FormerMember } from '../data'

/**
 * Owner: people who left the team and did not come back (033), by user id (their latest departure).
 * Gives a name and a « former staff » mark to old attendance and sales rows. Empty for a worker
 * (the server answers not_owner) or on error (logged by the data layer).
 */
export function useFormerMembers(pharmacyId: string): Map<string, FormerMember> {
  const [former, setFormer] = useState<Map<string, FormerMember>>(new Map())
  useEffect(() => {
    let active = true
    getFormerMembers(pharmacyId)
      .then((list) => {
        if (!active) return
        const byUser = new Map<string, FormerMember>()
        for (const f of list) if (f.user_id && !f.back && !byUser.has(f.user_id)) byUser.set(f.user_id, f)
        setFormer(byUser)
      })
      .catch(() => undefined)
    return () => {
      active = false
    }
  }, [pharmacyId])
  return former
}
