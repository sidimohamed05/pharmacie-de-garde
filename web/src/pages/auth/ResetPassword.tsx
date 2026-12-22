import { LoaderCircle } from 'lucide-react'
import { useState, type FormEvent } from 'react'
import { Link, useNavigate } from 'react-router'
import { useAuth } from '../../auth/context'
import { MIN_PASSWORD_LENGTH, authErrorMessage } from '../../auth/errors'
import { Alert, Form, PasswordField } from '../../components/Form'
import { Plural } from '../../components/Template'
import { Button } from '../../components/ui/Button'
import { updatePassword } from '../../data'
import { useI18n } from '../../i18n/context'
import { AuthCard } from './AuthCard'
import { linkClass } from './styles'

/** Opened from the reset email: Supabase signs the user in from the link, then we set the new password. */
export function ResetPassword() {
  const { t } = useI18n()
  const { session, loading } = useAuth()
  const navigate = useNavigate()
  const [password, setPassword] = useState('')
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<string | null>(null)
  const [done, setDone] = useState(false)

  const submit = async (event: FormEvent) => {
    event.preventDefault()
    setBusy(true)
    setError(null)
    try {
      await updatePassword(password)
      setDone(true)
      setTimeout(() => navigate('/pro', { replace: true }), 1500)
    } catch (e) {
      setError(authErrorMessage(e, t))
    } finally {
      setBusy(false)
    }
  }

  if (loading) {
    return (
      <AuthCard title={t.auth.resetTitle}>
        <p className="inline-flex items-center gap-2 text-slate">
          <LoaderCircle size={18} aria-hidden="true" className="motion-safe:animate-spin" />
          {t.auth.checkingLink}
        </p>
      </AuthCard>
    )
  }

  if (!session) {
    return (
      <AuthCard
        title={t.auth.resetTitle}
        footer={
          <Link to="/forgot-password" className={linkClass}>
            {t.auth.requestNewLink}
          </Link>
        }
      >
        <Alert kind="error">{t.auth.linkInvalid}</Alert>
      </AuthCard>
    )
  }

  return (
    <AuthCard title={t.auth.resetTitle}>
      {done ? (
        <Alert kind="success">{t.auth.resetDone}</Alert>
      ) : (
        <Form onSubmit={submit} className="flex flex-col gap-3.5">
          {error && <Alert kind="error">{error}</Alert>}
          <PasswordField
            label={t.auth.newPassword}
            autoComplete="new-password"
            required
            minLength={MIN_PASSWORD_LENGTH}
            hint={<Plural n={MIN_PASSWORD_LENGTH} forms={t.common.minChars} />}
            value={password}
            onChange={(e) => setPassword(e.target.value)}
          />
          <Button type="submit" size="lg" fullWidth loading={busy}>
            {busy ? t.auth.saving : t.auth.resetSubmit}
          </Button>
        </Form>
      )}
    </AuthCard>
  )
}
