import { CircleAlert, KeyRound, LogIn } from 'lucide-react'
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

const takenButton = (tone: 'dark' | 'light') =>
  `inline-flex min-h-11 items-center justify-center gap-1.5 rounded-control px-3 text-center text-sm font-semibold focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-teal ${
    tone === 'dark' ? 'bg-navy text-white' : 'border border-edge bg-white text-navy'
  }`

export function Signup() {
  const { t } = useI18n()
  const { session, loading: authLoading } = useAuth()
  const navigate = useNavigate()

  const [fullName, setFullName] = useState('')
  const [email, setEmail] = useState('')
  const [password, setPassword] = useState('')
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<string | null>(null)
  const [taken, setTaken] = useState<string | null>(null)

  if (!authLoading && session) return <Navigate to="/pro" replace />

  const submit = async (event: FormEvent) => {
    event.preventDefault()
    setBusy(true)
    setError(null)
    const cleanEmail = email.trim()
    try {
      const { signedIn, alreadyRegistered } = await signUp({ fullName: fullName.trim(), email: cleanEmail, password, redirectTo: redirectUrl('/pro') })
      if (alreadyRegistered) {
        setTaken(cleanEmail)
        setBusy(false)
        return
      }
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
        {taken && (
          <div role="alert" className="flex flex-col gap-3 rounded-control border border-warn-ink/30 bg-warn-soft p-3.5 text-warn-ink">
            <p className="inline-flex items-start gap-2 text-sm font-semibold">
              <CircleAlert size={18} aria-hidden="true" className="mt-0.5 shrink-0" />
              {t.auth.emailTaken}
            </p>
            <div className="grid grid-cols-2 gap-2">
              <Link to="/login" state={{ email: taken }} className={takenButton('dark')}>
                <LogIn size={18} aria-hidden="true" />
                {t.auth.login}
              </Link>
              <Link to="/forgot-password" state={{ email: taken }} className={takenButton('light')}>
                <KeyRound size={18} aria-hidden="true" />
                {t.auth.recoverPassword}
              </Link>
            </div>
          </div>
        )}
        <TextField label={t.auth.fullName} autoComplete="name" required minLength={2} value={fullName} onChange={(e) => setFullName(e.target.value)} />
        <TextField label={t.auth.email} type="email" dir="ltr" autoComplete="email" placeholder="name@example.com" required value={email} onChange={(e) => {
            setEmail(e.target.value)
            setTaken(null)
          }}
        />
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
