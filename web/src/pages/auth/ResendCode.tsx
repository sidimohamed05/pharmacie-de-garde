import { useEffect, useState } from 'react'
import { Num } from '../../components/Numbers'
import { Template } from '../../components/Template'
import { Button } from '../../components/ui/Button'
import { useI18n } from '../../i18n/context'

/** Supabase refuses a second email to the same address before 60 s. */
const COOLDOWN_MS = 60_000

/**
 * « Resend the code », locked while the countdown runs. `justSent`: an email has just left, so it
 * starts locked. `onResend` answers true when the email was sent (a failure does not lock).
 */
export function ResendCode({ justSent, disabled, onResend }: { justSent: boolean; disabled?: boolean; onResend: () => Promise<boolean> }) {
  const { t } = useI18n()
  // A deadline, not a counter: stays right while the person is away reading the email.
  const [until, setUntil] = useState(() => (justSent ? Date.now() + COOLDOWN_MS : 0))
  const [now, setNow] = useState(() => Date.now())
  const [busy, setBusy] = useState(false)
  const seconds = Math.max(0, Math.ceil((until - now) / 1000))
  const waiting = seconds > 0

  useEffect(() => {
    if (!waiting) return
    const id = window.setInterval(() => setNow(Date.now()), 500)
    return () => window.clearInterval(id)
  }, [waiting])

  const resend = async () => {
    setBusy(true)
    if (await onResend()) {
      setNow(Date.now())
      setUntil(Date.now() + COOLDOWN_MS)
    }
    setBusy(false)
  }

  return (
    <Button variant="soft" fullWidth onClick={() => void resend()} loading={busy} disabled={disabled || waiting}>
      {busy ? t.auth.resending : waiting ? <Template text={t.auth.resendIn} values={{ seconds: <Num value={seconds} /> }} /> : t.auth.resend}
    </Button>
  )
}
