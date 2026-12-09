import { LoaderCircle } from 'lucide-react'
import { useState, type FormEvent } from 'react'
import { Link, useNavigate } from 'react-router'
import { useAuth } from '../../auth/context'
import { MIN_PASSWORD_LENGTH, authErrorMessage } from '../../auth/errors'
import { Alert, Button, PasswordField } from '../../components/Form'
import { Plural } from '../../components/Template'
import { useI18n } from '../../i18n/context'
import { supabase } from '../../lib/supabase'
import { AuthCard, AuthLinks } from './AuthCard'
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
    const { error } = await supabase.auth.updateUser({ password })
    setBusy(false)
    if (error) {
      setError(authErrorMessage(error, t))
      return
    }
    setDone(true)
    setTimeout(() => navigate('/pro', { replace: true }), 1500)
  }

  if (loading) {
    return (
      <AuthCard title={t.auth.resetTitle}>
        <p className="inline-flex items-center gap-2 text-fg-muted">
          <LoaderCircle size={18} aria-hidden="true" className="motion-safe:animate-spin" />
          {t.auth.checkingLink}
        </p>
      </AuthCard>
    )
  }

  if (!session) {
    return (
      <AuthCard title={t.auth.resetTitle}>
        <Alert kind="error">{t.auth.linkInvalid}</Alert>
        <AuthLinks>
          <Link to="/forgot-password" className={linkClass}>
            {t.auth.requestNewLink}
          </Link>
        </AuthLinks>
      </AuthCard>
    )
  }

  return (
    <AuthCard title={t.auth.resetTitle}>
      {done ? (
        <Alert kind="success">{t.auth.resetDone}</Alert>
      ) : (
        <form onSubmit={submit} className="flex flex-col gap-4">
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
          <Button type="submit" loading={busy} loadingLabel={t.auth.saving}>
            {t.auth.resetSubmit}
          </Button>
        </form>
      )}
    </AuthCard>
  )
}
