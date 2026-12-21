import { useEffect, useState, useSyncExternalStore } from 'react'
import { getOfflineSavedAt, isUsingSavedData, subscribeUsingSavedData } from '../data'

function subscribeOnline(onChange: () => void): () => void {
  window.addEventListener('online', onChange)
  window.addEventListener('offline', onChange)
  return () => {
    window.removeEventListener('online', onChange)
    window.removeEventListener('offline', onChange)
  }
}

/** False when the device knows it has no connection (airplane mode). */
export function useOnline(): boolean {
  return useSyncExternalStore(subscribeOnline, () => navigator.onLine, () => true)
}

/**
 * What the citizen screens need to know: no connection at all, or a connection too weak to answer
 * (the data layer served the phone's saved copy). `stale` = either of them.
 */
export function useConnection(): { online: boolean; usingSaved: boolean; stale: boolean } {
  const online = useOnline()
  const usingSaved = useSyncExternalStore(subscribeUsingSavedData, isUsingSavedData, () => false)
  return { online, usingSaved, stale: !online || usingSaved }
}

/** When the local copy was last updated (oldest of the parts, ms), null = nothing saved. Read again when `key` changes. */
export function useOfflineSavedAt(key: unknown): number | null | undefined {
  const [savedAt, setSavedAt] = useState<number | null | undefined>(undefined)
  useEffect(() => {
    let active = true
    void getOfflineSavedAt().then(({ catalog, pharmacies }) => {
      if (!active) return
      const known = [catalog, pharmacies].filter((v): v is number => v !== null)
      setSavedAt(known.length ? Math.min(...known) : null)
    })
    return () => {
      active = false
    }
  }, [key])
  return savedAt
}
