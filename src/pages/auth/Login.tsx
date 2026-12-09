import { useState, type FormEvent } from 'react'
import { Link, Navigate, useLocation, useNavigate } from 'react-router'
import { useAuth } from '../../auth/context'
import { authErrorMessage } from '../../auth/errors'
import { Alert, Button, PasswordField, TextField } from '../../components/Form'
import { useI18n } from '../../i18n/context'
import { supabase } from '../../lib/supabase'
import { AuthCard, AuthLinks } from './AuthCard'
import { linkClass } from './styles'

export function Login() {
  const { t } = useI18n()
  const { session, loading: authLoading } = useAuth()
  const navigate = useNavigate()
  const location = useLocation()
  const from = (location.state as { from?: string } | null)?.from ?? '/pro'

  const [email, setEmail] = useState('')
  const [password, setPassword] = useState('')
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<{ message: string; unconfirmed: boolean } | null>(null)

  if (!authLoading && session) return <Navigate to={from} replace />

  const submit = async (event: FormEvent) => {
    event.preventDefault()
    setBusy(true)
    setError(null)
    const { error } = await supabase.auth.signInWithPassword({ email: email.trim(), password })
    setBusy(false)
    if (error) {
      setError({ message: authErrorMessage(error, t), unconfirmed: error.code === 'email_not_confirmed' })
      return
    }
    navigate(from, { replace: true })
  }

  return (
    <AuthCard title={t.auth.loginTitle}>
      <form onSubmit={submit} className="flex flex-col gap-4" noValidate={false}>
        {error && (
          <Alert kind="error">
            {error.message}
            {error.unconfirmed && (
              <>
                {' '}
                <Link to="/check-email" state={{ email: email.trim() }} className={linkClass}>
                  {t.auth.resend}
                </Link>
              </>
            )}
          </Alert>
        )}
        <TextField
          label={t.auth.email}
          type="email"
          dir="ltr"
          autoComplete="email"
          required
          value={email}
          onChange={(e) => setEmail(e.target.value)}
        />
        <PasswordField
          label={t.auth.password}
          autoComplete="current-password"
          required
          value={password}
          onChange={(e) => setPassword(e.target.value)}
        />
        <Button type="submit" loading={busy} loadingLabel={t.auth.loggingIn}>
          {t.auth.loginSubmit}
        </Button>
      </form>
      <AuthLinks>
        <Link to="/forgot-password" state={{ email: email.trim() }} className={linkClass}>
          {t.auth.forgotLink}
        </Link>
        <p>
          {t.auth.noAccount}{' '}
          <Link to="/signup" className={linkClass}>
            {t.auth.createAccount}
          </Link>
        </p>
      </AuthLinks>
    </AuthCard>
  )
}
