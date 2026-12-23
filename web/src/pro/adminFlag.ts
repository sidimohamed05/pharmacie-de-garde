import { useEffect, useState } from 'react'
import { useAuth } from '../auth/context'
import { getAdminStatus, type AdminStatus } from '../data'

// One question per signed-in account and page load: the sidebar, the phone bar and the settings share it.
let cache: { userId: string; answer: Promise<AdminStatus | null> } | null = null

export function askAdminStatusOnce(userId: string): Promise<AdminStatus | null> {
  if (cache?.userId !== userId) {
    cache = { userId, answer: getAdminStatus().catch(() => null) } // error logged by the data layer
  }
  return cache.answer
}

/** What the server says about the signed-in account as a supervisor; ready = the answer arrived (status null: the question failed). */
export function useAdminStatusState(): { ready: boolean; status: AdminStatus | null } {
  const { user } = useAuth()
  const userId = user?.id ?? null
  const [answer, setAnswer] = useState<{ userId: string; value: AdminStatus | null } | null>(null)
  useEffect(() => {
    if (!userId || user?.is_anonymous) return
    let active = true
    void askAdminStatusOnce(userId).then((value) => active && setAnswer({ userId, value }))
    return () => {
      active = false
    }
  }, [userId, user?.is_anonymous])
  return answer !== null && answer.userId === userId ? { ready: true, status: answer.value } : { ready: false, status: null }
}

/**
 * The signed-in account is a supervisor: only decides whether the links to /admin are shown
 * (the sign-in and second step happen on /admin). The server checks again on every supervisor function.
 */
export function useIsAdmin(): boolean {
  return useAdminStatusState().status?.is_admin === true
}
