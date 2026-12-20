import { useCallback, useState, useSyncExternalStore } from 'react'
import { NOUAKCHOTT } from '../lib/geo'
import { readStorage, writeStorage } from '../lib/storage'
import { isNight } from '../lib/sun'
import { useNow } from './useNow'

const KEY = 'dawai.map-night'
const DARK_QUERY = '(prefers-color-scheme: dark)'

function useDeviceDark(): boolean {
  return useSyncExternalStore(
    (onChange) => {
      const mq = window.matchMedia(DARK_QUERY)
      mq.addEventListener('change', onChange)
      return () => mq.removeEventListener('change', onChange)
    },
    () => window.matchMedia(DARK_QUERY).matches,
  )
}

/** The choice made with the button: « show X although automatic is Y ». */
function readChoice(auto: boolean): boolean | null {
  const [value, madeWhen] = (readStorage(KEY) ?? '').split(':')
  return madeWhen === String(auto) ? value === 'true' : null
}

/**
 * Night map: automatic (device in dark mode, or after sunset in Nouakchott), and a button to
 * switch. The person's choice holds until automatic changes (next sunset / sunrise).
 */
export function useMapNight(): { night: boolean; toggle: () => void } {
  const deviceDark = useDeviceDark()
  const auto = isNight(useNow(60_000), NOUAKCHOTT) || deviceDark
  const [, refresh] = useState(0)
  const night = readChoice(auto) ?? auto
  const toggle = useCallback(() => {
    writeStorage(KEY, `${!night}:${auto}`)
    refresh((n) => n + 1)
  }, [night, auto])
  return { night, toggle }
}
