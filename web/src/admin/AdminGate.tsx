import { useState, type FormEvent } from 'react'
import { authErrorMessage } from '../auth/errors'
import { useLoginLock } from '../auth/useLoginLock'
import { Alert, Form, PasswordField, TextField } from '../components/Form'
import { Button } from '../components/ui/Button'
import { signIn, verifyTotpCode } from '../data'
import { useI18n } from '../i18n/context'
import { AuthCard } from '../pages/auth/AuthCard'

/** /admin without a session: the supervisor's own sign-in (no sign-up, no pharmacy links). */
export function AdminLogin() {
  const { t } = useI18n()
  const [email, setEmail] = useState('')
  const [password, setPassword] = useState('')
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<string | null>(null)

  const lock = useLoginLock()

  const submit = async (event: FormEvent) => {
    event.preventDefault()
    setBusy(true)
    setError(null)
    try {
      await signIn(email.trim(), password) // the shell then asks the server who this is
    } catch (e) {
      setBusy(false)
      if (lock.start(e)) return
      setError(authErrorMessage(e, t))
    }
  }

  return (
    <AuthCard title={t.admin.gate.loginTitle}>
      <Form onSubmit={submit} className="flex flex-col gap-3.5" aria-label={t.admin.gate.loginTitle}>
        <p className="text-sm text-slate">{t.admin.gate.loginLead}</p>
        {lock.message && <Alert kind="error">{lock.message}</Alert>}
        {error && <Alert kind="error">{error}</Alert>}
        <TextField label={t.auth.email} type="email" dir="ltr" autoComplete="email" required value={email} onChange={(e) => setEmail(e.target.value)} />
        <PasswordField label={t.auth.password} autoComplete="current-password" required value={password} onChange={(e) => setPassword(e.target.value)} />
        <Button type="submit" size="lg" fullWidth loading={busy} disabled={lock.locked}>
          {busy ? t.auth.loggingIn : t.auth.loginSubmit}
        </Button>
      </Form>
    </AuthCard>
  )
}

/** Second step: the 6-digit code of the authenticator app. */
export function MfaChallenge({ onDone, onOtherAccount }: { onDone: () => void; onOtherAccount: () => void }) {
  const { t } = useI18n()
  const [code, setCode] = useState('')
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<string | null>(null)

  const submit = async (event: FormEvent) => {
    event.preventDefault()
    setBusy(true)
    setError(null)
    try {
      await verifyTotpCode(code)
      onDone()
    } catch {
      setError(t.admin.gate.mfaWrong)
      setCode('')
      setBusy(false)
    }
  }

  return (
    <AuthCard title={t.admin.gate.mfaTitle}>
      <Form onSubmit={submit} className="flex flex-col gap-3.5" aria-label={t.admin.gate.mfaTitle}>
        <p className="text-sm text-slate">{t.admin.gate.mfaLead}</p>
        {error && <Alert kind="error">{error}</Alert>}
        <TextField
          label={t.admin.gate.mfaCode}
          dir="ltr"
          inputMode="numeric"
          autoComplete="one-time-code"
          pattern="[0-9 ]{6,7}"
          maxLength={7}
          required
          autoFocus
          value={code}
          onChange={(e) => setCode(e.target.value)}
        />
        <Button type="submit" size="lg" fullWidth loading={busy}>
          {t.admin.gate.mfaSubmit}
        </Button>
        <button type="button" onClick={onOtherAccount} className="self-center text-sm font-semibold text-teal-dark hover:underline">
          {t.admin.gate.otherAccount}
        </button>
      </Form>
    </AuthCard>
  )
}
