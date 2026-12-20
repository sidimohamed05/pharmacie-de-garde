import { useState } from 'react'
import { getMySubscription, type MySubscription } from '../data'
import { useLiveQuery } from '../hooks/useLiveQuery'
import { readStorage, writeStorage } from '../lib/storage'

const POLL_MS = 10 * 60_000 // a page left open all day still sees the end come

/** Subscription of the pharmacy; `reload` after a code was accepted. */
export function useSubscription(pharmacyId: string) {
  return useLiveQuery(pharmacyId, () => getMySubscription(pharmacyId), undefined, POLL_MS)
}

/** The reminder that applies now: 7, 3 or 1 (days before the end, from the server), or null. */
export function reminderStep(s: MySubscription): number | null {
  if (s.status === 'expired') return null
  const steps = s.reminder_days.filter((d) => s.days_left <= d)
  return steps.length > 0 ? Math.min(...steps) : null
}

const DISMISSED_KEY = 'dawai.subscription-reminder'

/** « Later » hides the reminder until the next step (7 → 3 → 1). */
export function useReminder(s: MySubscription | null): { step: number | null; dismiss: () => void } {
  const step = s ? reminderStep(s) : null
  const key = s && step !== null ? `${s.ends_at}|${step}` : null
  const [dismissed, setDismissed] = useState(() => readStorage(DISMISSED_KEY))
  return {
    step: key !== null && key !== dismissed ? step : null,
    dismiss: () => {
      if (!key) return
      writeStorage(DISMISSED_KEY, key)
      setDismissed(key)
    },
  }
}
