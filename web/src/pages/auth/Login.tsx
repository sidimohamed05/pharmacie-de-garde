import { useState, type FormEvent } from 'react'
import { Link, Navigate, useLocation, useNavigate, useSearchParams } from 'react-router'
import { useAuth } from '../../auth/context'
import { authErrorMessage } from '../../auth/errors'
import { useLoginLock } from '../../auth/useLoginLock'
import { Alert, Form, PasswordField, TextField } from '../../components/Form'
import { Button } from '../../components/ui/Button'
import { DataError, signIn } from '../../data'
import { useI18n } from '../../i18n/context'
import { AuthCard } from './AuthCard'
import { linkClass } from './styles'

// No « sign in with your face » button: the face is only checked for clocking in (1:1, once signed in).
export function Login() {
  const { t } = useI18n()
  const { session, loading: authLoading } = useAuth()
  const navigate = useNavigate()
  const location = useLocation()
  const asViewer = useSearchParams()[0].get('as') === 'viewer'
  const from = (location.state as { from?: string } | null)?.from ?? '/pro'

  const [email, setEmail] = useState((location.state as { email?: string } | null)?.email ?? '')
  const [password, setPassword] = useState('')
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<{ message: string; unconfirmed: boolean } | null>(null)

  const lock = useLoginLock()

  if (!authLoading && session) return <Navigate to={from} replace />

  const submit = async (event: FormEvent) => {
    event.preventDefault()
    setBusy(true)
    setError(null)
    try {
      await signIn(email.trim(), password)
      navigate(from, { replace: true })
    } catch (e) {
      setBusy(false)
      if (lock.start(e)) return
      const code = e instanceof DataError ? (e.cause as { code?: string } | null)?.code : undefined
      setError({ message: authErrorMessage(e, t), unconfirmed: code === 'email_not_confirmed' })
    }
  }

  return (
    <AuthCard
      title={asViewer ? t.viewer.auth.signupTitle : t.proAuth.loginHero}
      accent={asViewer ? undefined : t.proAuth.loginAccent}
      space={asViewer ? t.viewer.auth.space : undefined}
      footer={
        <p>
          {asViewer ? t.viewer.auth.kindViewer : t.proAuth.newPharmacy}{' '}
          <Link to={asViewer ? '/signup?as=viewer' : '/signup'} state={{ from }} className={linkClass}>
            {t.auth.createAccount}
          </Link>
        </p>
      }
    >
      <Form onSubmit={submit} className="flex flex-col gap-3.5" aria-label={t.auth.loginTitle}>
        {lock.message && <Alert kind="error">{lock.message}</Alert>}
        {error && (
          <Alert kind="error">
            {error.message}
            {error.unconfirmed && (
              <>
                {' '}
                <Link to="/check-email" state={{ email: email.trim() }} className={linkClass}>
                  {t.auth.enterCode}
                </Link>
              </>
            )}
          </Alert>
        )}
        <TextField label={t.auth.email} type="email" dir="ltr" autoComplete="email" placeholder="name@example.com" required value={email} onChange={(e) => setEmail(e.target.value)} />
        <div className="flex flex-col gap-1">
          <PasswordField label={t.auth.password} autoComplete="current-password" required value={password} onChange={(e) => setPassword(e.target.value)} />
          <Link to="/forgot-password" state={{ email: email.trim() }} className={`self-end text-xs ${linkClass}`}>
            {t.auth.forgotLink}
          </Link>
        </div>
        <Button type="submit" size="lg" fullWidth loading={busy} disabled={lock.locked}>
          {busy ? t.auth.loggingIn : t.auth.loginSubmit}
        </Button>
      </Form>
    </AuthCard>
  )
}
