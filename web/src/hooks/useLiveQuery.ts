import { useCallback, useEffect, useMemo, useRef, useState } from 'react'
import type { Unsubscribe } from '../data'

const RELOAD_DELAY_MS = 300 // several Realtime events in a row → one reload

export type LiveQuery<T> = { state: 'loading' } | { state: 'error' } | { state: 'ok'; data: T }

export type LiveQueryResult<T> = LiveQuery<T> & {
  /** Reads again now; resolves when the new data is in (a failed read keeps the previous data). */
  reload: () => Promise<void>
}

/**
 * Loads `load()` for `key`, then reloads it each time `subscribe` signals a change.
 * `key` null = nothing to load. The functions are read from a ref: only `key` restarts it.
 * `pollMs`: for lists that must never stay stale. Also reloads at this interval and when the page
 * comes back (visible again), since events sent while disconnected are never replayed.
 * Every query also reloads when the connection comes back (it may be showing the saved copy).
 */
export function useLiveQuery<T>(
  key: string | null,
  load: () => Promise<T>,
  subscribe?: (onChange: () => void) => Unsubscribe,
  pollMs?: number,
): LiveQueryResult<T> {
  const fns = useRef({ load, subscribe })
  useEffect(() => {
    fns.current = { load, subscribe }
  })
  const runRef = useRef<() => Promise<void>>(() => Promise.resolve())
  const [result, setResult] = useState<{ key: string; value: LiveQuery<T> } | null>(null)

  useEffect(() => {
    if (key === null) return
    let active = true
    let timer: number | undefined
    let started = 0
    let applied = 0
    const run = async () => {
      const seq = ++started
      try {
        const data = await fns.current.load()
        // An older read that answers after a newer one must not bring old data back.
        if (!active || seq < applied) return
        applied = seq
        setResult({ key, value: { state: 'ok', data } })
      } catch {
        if (active) setResult((prev) => (prev?.key === key && prev.value.state === 'ok' ? prev : { key, value: { state: 'error' } }))
      }
    }
    runRef.current = run
    let unsubscribe: Unsubscribe = () => {}
    try {
      // Subscribe before the first read, so no change is lost in between.
      unsubscribe =
        fns.current.subscribe?.(() => {
          window.clearTimeout(timer)
          timer = window.setTimeout(run, RELOAD_DELAY_MS)
        }) ?? (() => {})
    } catch {
      // Not configured: the read fails too and reports the error.
    }
    void run()
    const onBack = () => {
      if (document.visibilityState === 'visible') void run()
    }
    const poll = pollMs ? window.setInterval(onBack, pollMs) : undefined
    if (pollMs) document.addEventListener('visibilitychange', onBack)
    // Back online: a screen showing the phone's saved copy reads the server again.
    window.addEventListener('online', onBack)
    return () => {
      active = false
      window.clearInterval(poll)
      document.removeEventListener('visibilitychange', onBack)
      window.removeEventListener('online', onBack)
      window.clearTimeout(timer)
      unsubscribe()
    }
  }, [key, pollMs])

  const reload = useCallback(() => runRef.current(), [])
  const value = key !== null && result?.key === key ? result.value : null
  return useMemo(() => ({ ...(value ?? { state: 'loading' as const }), reload }), [value, reload])
}
