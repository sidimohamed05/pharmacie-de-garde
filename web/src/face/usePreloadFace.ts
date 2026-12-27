import { useEffect } from 'react'
import { getFaceStatus } from '../data'
import { preloadFaceModels } from './engine'
import { mayPreload, type Connection } from './loading'

/** Lets the page settle first: the dashboard's own data comes before 12 MB of models. */
const PRELOAD_DELAY_MS = 3000

/** Downloads face recognition in the background for an account that has enrolled a face. */
export function usePreloadFace(enabled: boolean): void {
  useEffect(() => {
    if (!enabled) return
    let active = true
    const allowed = () => mayPreload(navigator.onLine, (navigator as { connection?: Connection }).connection)
    const timer = window.setTimeout(() => {
      if (!allowed()) return
      getFaceStatus()
        .then((status) => {
          if (active && status.enrolled && allowed()) preloadFaceModels()
        })
        .catch(() => {}) // only a head start: the clock-in page loads them anyway
    }, PRELOAD_DELAY_MS)
    return () => {
      active = false
      window.clearTimeout(timer)
    }
  }, [enabled])
}
