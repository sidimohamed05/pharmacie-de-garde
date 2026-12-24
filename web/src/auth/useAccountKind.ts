import { useEffect, useState } from 'react'
import { getMyAccountKind, type AccountKind } from '../data'
import { useAuth } from './context'

/** Kind of account per user, kept for the life of the page (it only changes by a supervisor, 044). */
const known = new Map<string, AccountKind>()

/**
 * The kind of the signed-in account: 'pharmacist' (owner or worker) or 'viewer' (group manager).
 * `kind` is null while it is being read (and when nobody is signed in); `loading` is true only in the first case.
 * An unreadable answer counts as a pharmacist: the server refuses whatever the page would show.
 */
export function useAccountKind(): { kind: AccountKind | null; loading: boolean } {
  const { user } = useAuth()
  const id = user?.id ?? null
  const [kind, setKind] = useState<AccountKind | null>(id ? (known.get(id) ?? null) : null)

  useEffect(() => {
    if (!id) {
      setKind(null)
      return
    }
    let live = true
    setKind(known.get(id) ?? null)
    getMyAccountKind(id)
      .then((k) => {
        known.set(id, k)
        if (live) setKind(k)
      })
      .catch(() => live && setKind((current) => current ?? 'pharmacist'))
    return () => {
      live = false
    }
  }, [id])

  return { kind, loading: id !== null && kind === null }
}
