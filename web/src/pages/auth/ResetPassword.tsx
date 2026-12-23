import { LoaderCircle } from 'lucide-react'
import { useMemo, useState, type FormEvent } from 'react'
import { Link, useNavigate } from 'react-router'
import { useAuth } from '../../auth/context'
import { MIN_PASSWORD_LENGTH, authErrorMessage, needsMfa } from '../../auth/errors'
import { MfaChallenge } from '../../admin/AdminGate'
import { Alert, Form, PasswordField } from '../../components/Form'
import { Plural } from '../../components/Template'
import { Button } from '../../components/ui/Button'
import { signOut, updatePassword, verifyRecoveryToken } from '../../data'
import { useI18n } from '../../i18n/context'
import { isNativeApp } from '../../lib/native'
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

  // The email link comes back in one of three shapes: ?token_hash= (our template; used on a button press so mail
  // scanners cannot burn it), #access_token= (default template, read by supabase-js), or an error (#error_code=…).
  const link = useMemo(() => {
    const query = new URLSearchParams(window.location.search)
    const hash = new URLSearchParams(window.location.hash.replace(/^#/, ''))
    return { tokenHash: query.get('token_hash'), failed: Boolean(hash.get('error_code') || hash.get('error') || query.get('error_code')) }
  }, [])
  const [tokenHash, setTokenHash] = useState(link.tokenHash)
  const [mfaStep, setMfaStep] = useState(false)
  const [usedMfa, setUsedMfa] = useState(false)

  const finish = async (mfa: boolean) => {
    setDone(true)
    if (mfa) {
      // Supervisor: leave the recovery session so the next sign-in asks for the authenticator code again.
      await signOut().catch(() => undefined)
      setTimeout(() => navigate('/admin', { replace: true }), 2500)
    } else {
      setTimeout(() => navigate('/pro', { replace: true }), 1500)
    }
  }

  const save = async (mfa = false) => {
    setBusy(true)
    setError(null)
    try {
      await updatePassword(password)
      await finish(mfa)
    } catch (e) {
      if (needsMfa(e) && !mfa) setMfaStep(true)
      else setError(authErrorMessage(e, t))
    } finally {
      setBusy(false)
    }
  }

  const submit = (event: FormEvent) => {
    event.preventDefault()
    void save()
  }

  const confirmLink = async () => {
    setBusy(true)
    setError(null)
    try {
      await verifyRecoveryToken(tokenHash ?? '')
      setTokenHash(null)
      window.history.replaceState(null, '', window.location.pathname)
    } catch (e) {
      setTokenHash(null)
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

  if (tokenHash && !session) {
    return (
      <AuthCard title={t.auth.resetTitle}>
        <div className="flex flex-col gap-3.5">
          <p className="text-sm text-slate">{t.auth.linkContinueLead}</p>
          <Button size="lg" fullWidth loading={busy} onClick={() => void confirmLink()}>
            {t.auth.linkContinue}
          </Button>
        </div>
      </AuthCard>
    )
  }

  if (mfaStep && session && !done) {
    return (
      <MfaChallenge
        onDone={() => {
          setMfaStep(false)
          setUsedMfa(true)
          void save(true)
        }}
        onOtherAccount={() => navigate('/login')}
      />
    )
  }

  if (!session && !done) {
    return (
      <AuthCard
        title={t.auth.resetTitle}
        footer={
          <Link to="/forgot-password" className={linkClass}>
            {t.auth.requestNewLink}
          </Link>
        }
      >
        <Alert kind="error">{error ?? (link.failed ? t.auth.errors.linkExpired : t.auth.linkInvalid)}</Alert>
      </AuthCard>
    )
  }

  return (
    <AuthCard title={t.auth.resetTitle}>
      {done ? (
        <div className="flex flex-col gap-3">
          <Alert kind="success">{t.auth.resetDone}</Alert>
          {usedMfa && <p className="text-sm text-slate">{t.auth.signInAgain}</p>}
          {!isNativeApp && /Android/i.test(navigator.userAgent) && (
            <a href="dawai://open/login" className={linkClass}>
              {t.auth.openApp}
            </a>
          )}
        </div>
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
