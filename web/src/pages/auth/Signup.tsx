import { useState, type FormEvent } from 'react'
import { Link, Navigate, useNavigate } from 'react-router'
import { redirectUrl, useAuth } from '../../auth/context'
import { MIN_PASSWORD_LENGTH, authErrorMessage } from '../../auth/errors'
import { Alert, PasswordField, TextField } from '../../components/Form'
import { Plural } from '../../components/Template'
import { Button } from '../../components/ui/Button'
import { signUp } from '../../data'
import { useI18n } from '../../i18n/context'
import { AuthCard } from './AuthCard'
import { linkClass } from './styles'

export function Signup() {
  const { t } = useI18n()
  const { session, loading: authLoading } = useAuth()
  const navigate = useNavigate()

  const [fullName, setFullName] = useState('')
  const [email, setEmail] = useState('')
  const [password, setPassword] = useState('')
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<string | null>(null)

  if (!authLoading && session) return <Navigate to="/pro" replace />

  const submit = async (event: FormEvent) => {
    event.preventDefault()
    setBusy(true)
    setError(null)
    const cleanEmail = email.trim()
    try {
      const { signedIn } = await signUp({ fullName: fullName.trim(), email: cleanEmail, password, redirectTo: redirectUrl('/pro') })
      // Email confirmation disabled in the project: the user is already signed in.
      if (signedIn) navigate('/pro', { replace: true })
      else navigate('/check-email', { state: { email: cleanEmail } })
    } catch (e) {
      setError(authErrorMessage(e, t))
      setBusy(false)
    }
  }

  return (
    <AuthCard
      title={t.auth.signupTitle}
      footer={
        <p>
          {t.auth.haveAccount}{' '}
          <Link to="/login" className={linkClass}>
            {t.auth.login}
          </Link>
        </p>
      }
    >
      <form onSubmit={submit} className="flex flex-col gap-3.5">
        {error && <Alert kind="error">{error}</Alert>}
        <TextField label={t.auth.fullName} autoComplete="name" required minLength={2} value={fullName} onChange={(e) => setFullName(e.target.value)} />
        <TextField label={t.auth.email} type="email" dir="ltr" autoComplete="email" placeholder="name@example.com" required value={email} onChange={(e) => setEmail(e.target.value)} />
        <PasswordField
          label={t.auth.password}
          autoComplete="new-password"
          required
          minLength={MIN_PASSWORD_LENGTH}
          hint={<Plural n={MIN_PASSWORD_LENGTH} forms={t.common.minChars} />}
          value={password}
          onChange={(e) => setPassword(e.target.value)}
        />
        <Button type="submit" size="lg" fullWidth loading={busy}>
          {busy ? t.auth.signingUp : t.auth.signupSubmit}
        </Button>
      </form>
    </AuthCard>
  )
}
