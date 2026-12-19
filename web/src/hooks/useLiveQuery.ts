import { useEffect, useRef, useState } from 'react'
import type { Unsubscribe } from '../data'

const RELOAD_DELAY_MS = 300 // several Realtime events in a row → one reload

export type LiveQuery<T> = { state: 'loading' } | { state: 'error' } | { state: 'ok'; data: T }

/**
 * Loads `load()` for `key`, then reloads it each time `subscribe` signals a change.
 * `key` null = nothing to load. The functions are read from a ref: only `key` restarts it.
 */
export function useLiveQuery<T>(
  key: string | null,
  load: () => Promise<T>,
  subscribe?: (onChange: () => void) => Unsubscribe,
): LiveQuery<T> {
  const fns = useRef({ load, subscribe })
  useEffect(() => {
    fns.current = { load, subscribe }
  })
  const [result, setResult] = useState<{ key: string; value: LiveQuery<T> } | null>(null)

  useEffect(() => {
    if (key === null) return
    let active = true
    let timer: number | undefined
    const run = () =>
      fns.current
        .load()
        .then((data) => active && setResult({ key, value: { state: 'ok', data } }))
        .catch(() => active && setResult((prev) => (prev?.key === key && prev.value.state === 'ok' ? prev : { key, value: { state: 'error' } })))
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
    return () => {
      active = false
      window.clearTimeout(timer)
      unsubscribe()
    }
  }, [key])

  return key !== null && result?.key === key ? result.value : { state: 'loading' }
}
