import { useCallback, useEffect, useRef, useState } from 'react'
import { reportMockLocation } from '../data'
import { saleFix } from '../lib/location'
import { saleDeviceToken } from '../lib/saleDevice'
import {
  FIX_MAX_AGE_MS,
  needsPosition,
  positionOf,
  saleProblem,
  type SaleFix,
  type SaleLocationRule,
  type SalePosition,
  type SaleProblem,
} from '../lib/saleLocation'

export type SaleCheck = { ok: true; location: SalePosition | null; device: string | null } | { ok: false }

/**
 * The position of a sale (059): read when the screen opens and again at confirm time when the fix is old or was
 * refused. No tracking. `rule` null or off: nothing is read.
 */
export function useSaleLocation(pharmacyId: string, rule: SaleLocationRule | null | undefined) {
  const required = needsPosition(rule)
  const [problem, setProblem] = useState<SaleProblem | null>(null)
  const [reading, setReading] = useState(false)
  const [inside, setInside] = useState(false)
  const fix = useRef<SaleFix | null>(null)
  const pending = useRef<Promise<SaleFix> | null>(null)
  const current = useRef(rule)
  useEffect(() => {
    current.current = rule
  }, [rule])

  const show = useCallback((next: SaleProblem | null) => {
    setProblem(next)
    setInside(next === null)
  }, [])

  const read = useCallback(() => {
    pending.current ??= (async () => {
      setReading(true)
      const next = await saleFix()
      fix.current = next
      if (current.current) show(saleProblem(current.current, next))
      setReading(false)
      pending.current = null
      return next
    })()
    return pending.current
  }, [show])

  // When the screen opens, and when the rule changes (turned on, radius, device approved or revoked).
  useEffect(() => {
    if (required) void read()
  }, [required, rule?.radius_m, read])

  const check = async (): Promise<SaleCheck> => {
    const device = saleDeviceToken()
    if (!rule || !required) return { ok: true, location: null, device }
    let now = fix.current
    if (!now || !now.ok || Date.now() - now.at > FIX_MAX_AGE_MS || saleProblem(rule, now) !== null) now = await read()
    const found = saleProblem(rule, now)
    show(found)
    if (found?.kind === 'mock') void reportMockLocation(pharmacyId, positionOf(now, Date.now()))
    return found ? { ok: false } : { ok: true, location: positionOf(now, Date.now()), device }
  }

  /** The server refused for the position: shown here (with its distance) rather than as a plain error. */
  const refused = (error: unknown): boolean => {
    const e = error as { message?: string; details?: string | null }
    const kind =
      e.message === 'outside_pharmacy' ? 'outside' : e.message === 'mock_location' ? 'mock' : e.message === 'location_inaccurate' ? 'inaccurate' : null
    if (!kind) return false
    fix.current = null
    show(kind === 'outside' ? { kind, distance: Number(e.details) || 0 } : { kind })
    return true
  }

  return { required, problem: required ? problem : null, reading: required && reading, inside: required && inside, check, refused, retry: () => void read() }
}
