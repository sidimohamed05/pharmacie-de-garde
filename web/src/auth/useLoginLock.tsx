import { useEffect, useState } from 'react'
import { Ltr } from '../components/Numbers'
import { Template } from '../components/Template'
import { useI18n } from '../i18n/context'
import { lockSeconds } from './errors'

/**
 * The wait after too many failed sign-ins, counted down every second. `locked`: keep the button off.
 * `message`: the sentence with the time left (« 0:45 »), null once the wait is over.
 * `start(error)`: true if the error is that lock.
 */
export function useLoginLock() {
  const { t } = useI18n()
  const [until, setUntil] = useState(0)
  const [now, setNow] = useState(0)

  useEffect(() => {
    if (!until) return
    // Read from the clock, not counted: still right after the tab was asleep.
    const timer = window.setInterval(() => {
      setNow(Date.now())
      if (Date.now() >= until) window.clearInterval(timer)
    }, 250)
    return () => window.clearInterval(timer)
  }, [until])

  const left = Math.max(0, Math.ceil((until - now) / 1000))

  return {
    locked: left > 0,
    message: left > 0 && (
      <Template
        text={t.auth.errors.loginLocked}
        values={{
          // role="timer": screen readers do not read every tick aloud.
          time: (
            <span role="timer">
              <Ltr>{`${Math.floor(left / 60)}:${String(left % 60).padStart(2, '0')}`}</Ltr>
            </span>
          ),
        }}
      />
    ),
    start(error: unknown): boolean {
      const seconds = lockSeconds(error)
      if (seconds === null) return false
      const from = Date.now()
      setNow(from)
      setUntil(from + seconds * 1000)
      return true
    },
  }
}
