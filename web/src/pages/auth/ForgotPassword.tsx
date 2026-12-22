import { useState, type FormEvent } from 'react'
import { Link, useLocation } from 'react-router'
import { redirectUrl } from '../../auth/context'
import { authErrorMessage } from '../../auth/errors'
import { Alert, Form, TextField } from '../../components/Form'
import { Button } from '../../components/ui/Button'
import { sendPasswordReset } from '../../data'
import { useI18n } from '../../i18n/context'
import { AuthCard } from './AuthCard'
import { linkClass } from './styles'

export function ForgotPassword() {
  const { t } = useI18n()
  const initialEmail = (useLocation().state as { email?: string } | null)?.email ?? ''
  const [email, setEmail] = useState(initialEmail)
  const [busy, setBusy] = useState(false)
  const [sent, setSent] = useState(false)
  const [error, setError] = useState<string | null>(null)

  const submit = async (event: FormEvent) => {
    event.preventDefault()
    setBusy(true)
    setError(null)
    try {
      await sendPasswordReset(email.trim(), redirectUrl('/reset-password'))
      setSent(true) // Same message whether or not the email exists (no account enumeration).
    } catch (e) {
      setError(authErrorMessage(e, t))
    } finally {
      setBusy(false)
    }
  }

  return (
    <AuthCard
      title={t.auth.forgotTitle}
      footer={
        <Link to="/login" className={linkClass}>
          {t.auth.login}
        </Link>
      }
    >
      {sent ? (
        <Alert kind="success">{t.auth.forgotSent}</Alert>
      ) : (
        <Form onSubmit={submit} className="flex flex-col gap-3.5">
          <p className="text-sm text-slate">{t.auth.forgotText}</p>
          {error && <Alert kind="error">{error}</Alert>}
          <TextField label={t.auth.email} type="email" dir="ltr" autoComplete="email" placeholder="name@example.com" required value={email} onChange={(e) => setEmail(e.target.value)} />
          <Button type="submit" size="lg" fullWidth loading={busy}>
            {busy ? t.auth.sending : t.auth.forgotSubmit}
          </Button>
        </Form>
      )}
    </AuthCard>
  )
}
