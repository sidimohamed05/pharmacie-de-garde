import { useCallback, useEffect, useState } from 'react'

/*
 * Device compass, when the phone has one: heading in degrees clockwise from north.
 * Android (Chrome, app WebView): deviceorientationabsolute. iPhone: webkitCompassHeading, after a
 * permission asked from a tap (start()). Nothing at all on a computer: heading stays null.
 */

type IOSOrientationEvent = DeviceOrientationEvent & { webkitCompassHeading?: number }
type IOSDeviceOrientation = typeof DeviceOrientationEvent & { requestPermission?: () => Promise<'granted' | 'denied'> }

function screenAngle(): number {
  return typeof screen !== 'undefined' && screen.orientation ? screen.orientation.angle : 0
}

export function useCompass(): { heading: number | null; start: () => Promise<void>; active: boolean } {
  const [heading, setHeading] = useState<number | null>(null)
  const [active, setActive] = useState(false)

  const start = useCallback(async () => {
    const DOE = (typeof DeviceOrientationEvent === 'undefined' ? null : DeviceOrientationEvent) as IOSDeviceOrientation | null
    if (!DOE) return
    if (typeof DOE.requestPermission === 'function') {
      try {
        if ((await DOE.requestPermission()) !== 'granted') return
      } catch {
        return
      }
    }
    setActive(true)
  }, [])

  useEffect(() => {
    if (!active) return
    const onAbsolute = (e: DeviceOrientationEvent) => {
      if (e.alpha == null) return
      setHeading((360 - e.alpha + screenAngle()) % 360)
    }
    const onIOS = (e: Event) => {
      const h = (e as IOSOrientationEvent).webkitCompassHeading
      if (typeof h === 'number') setHeading((h + screenAngle()) % 360)
    }
    window.addEventListener('deviceorientationabsolute', onAbsolute as EventListener)
    window.addEventListener('deviceorientation', onIOS)
    return () => {
      window.removeEventListener('deviceorientationabsolute', onAbsolute as EventListener)
      window.removeEventListener('deviceorientation', onIOS)
    }
  }, [active])

  return { heading, start, active }
}
