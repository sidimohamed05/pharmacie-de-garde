import { useEffect, useState } from 'react'
import { useAuth } from '../auth/context'
import { isAdmin } from '../data'

// One question per signed-in account and page load: the sidebar, the phone bar and the settings share it.
let cache: { userId: string; answer: Promise<boolean> } | null = null

function askOnce(userId: string): Promise<boolean> {
  if (cache?.userId !== userId) {
    cache = { userId, answer: isAdmin().catch(() => false) } // error logged by the data layer
  }
  return cache.answer
}

/**
 * The signed-in pharmacist is a supervisor: only decides whether the links to /admin are shown.
 * The server checks again on every supervisor function (private.assert_admin).
 */
export function useIsAdmin(): boolean {
  const { user } = useAuth()
  const userId = user?.id ?? null
  const [admin, setAdmin] = useState<{ userId: string; value: boolean } | null>(null)
  useEffect(() => {
    if (!userId || user?.is_anonymous) return
    let active = true
    void askOnce(userId).then((value) => active && setAdmin({ userId, value }))
    return () => {
      active = false
    }
  }, [userId, user?.is_anonymous])
  return admin !== null && admin.userId === userId && admin.value
}
