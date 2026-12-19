import { useState, type FormEvent } from 'react'
import { Link, useLocation } from 'react-router'
import { redirectUrl } from '../../auth/context'
import { authErrorMessage } from '../../auth/errors'
import { Alert, Button, TextField } from '../../components/Form'
import { useI18n } from '../../i18n/context'
import { supabase } from '../../lib/supabase'
import { AuthCard, AuthLinks } from './AuthCard'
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
    const { error } = await supabase.auth.resetPasswordForEmail(email.trim(), {
      redirectTo: redirectUrl('/reset-password'),
    })
    setBusy(false)
    if (error) setError(authErrorMessage(error, t))
    else setSent(true) // Same message whether or not the email exists (no account enumeration).
  }

  return (
    <AuthCard title={t.auth.forgotTitle}>
      {sent ? (
        <Alert kind="success">{t.auth.forgotSent}</Alert>
      ) : (
        <form onSubmit={submit} className="flex flex-col gap-4">
          <p className="text-sm text-fg-muted">{t.auth.forgotText}</p>
          {error && <Alert kind="error">{error}</Alert>}
          <TextField
            label={t.auth.email}
            type="email"
            dir="ltr"
            autoComplete="email"
            required
            value={email}
            onChange={(e) => setEmail(e.target.value)}
          />
          <Button type="submit" loading={busy} loadingLabel={t.auth.sending}>
            {t.auth.forgotSubmit}
          </Button>
        </form>
      )}
      <AuthLinks>
        <Link to="/login" className={linkClass}>
          {t.auth.login}
        </Link>
      </AuthLinks>
    </AuthCard>
  )
}
