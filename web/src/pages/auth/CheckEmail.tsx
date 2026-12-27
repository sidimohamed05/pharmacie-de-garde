import { MailCheck } from 'lucide-react'
import { useState, type FormEvent } from 'react'
import { Link, Navigate, useLocation } from 'react-router'
import { redirectUrl, useAuth } from '../../auth/context'
import { authErrorMessage } from '../../auth/errors'
import { Alert, Form, TextField } from '../../components/Form'
import { Ltr } from '../../components/Numbers'
import { Template } from '../../components/Template'
import { Button } from '../../components/ui/Button'
import { EMAIL_CODE_LENGTH, resendConfirmation, verifySignupCode } from '../../data'
import { useI18n } from '../../i18n/context'
import { AuthCard } from './AuthCard'
import { CodeField } from './CodeField'
import { ResendCode } from './ResendCode'
import { linkClass } from './styles'

/** After sign-up: the person types the code of the confirmation email. */
export function CheckEmail() {
  const { t } = useI18n()
  const { session, loading: authLoading } = useAuth()
  const state = useLocation().state as { email?: string; sent?: boolean } | null
  // No email in the state (address typed, app reopened): the person gives it again.
  const [email, setEmail] = useState(state?.email ?? '')
  const [code, setCode] = useState('')
  const [busy, setBusy] = useState(false)
  const [result, setResult] = useState<{ kind: 'success' | 'error'; text: string } | null>(null)

  // Signed in by the code (or already): on to the pharmacist space.
  if (!authLoading && session) return <Navigate to="/pro" replace />

  const submit = async (event: FormEvent) => {
    event.preventDefault()
    setBusy(true)
    setResult(null)
    try {
      await verifySignupCode(email.trim(), code)
    } catch (e) {
      setResult({ kind: 'error', text: authErrorMessage(e, t) })
      setBusy(false)
    }
  }

  const resend = async () => {
    setResult(null)
    try {
      await resendConfirmation(email.trim(), redirectUrl('/pro'))
      setResult({ kind: 'success', text: t.auth.resent })
      return true
    } catch (e) {
      setResult({ kind: 'error', text: authErrorMessage(e, t) })
      return false
    }
  }

  return (
    <AuthCard
      title={t.auth.checkEmailTitle}
      footer={
        <Link to="/login" className={linkClass}>
          {t.auth.login}
        </Link>
      }
    >
      <div className="flex items-start gap-3">
        <span className="flex size-12 shrink-0 items-center justify-center rounded-2xl bg-teal-soft text-teal-dark">
          <MailCheck size={24} aria-hidden="true" />
        </span>
        <div className="flex flex-col gap-2">
          {state?.email && (
            <p>
              <Template text={t.auth.checkEmailText} values={{ email: <Ltr className="font-semibold">{state.email}</Ltr> }} />
            </p>
          )}
          <p className="text-sm text-slate">{t.auth.checkEmailHelp}</p>
        </div>
      </div>
      <Form onSubmit={submit} className="flex flex-col gap-3.5">
        {result && <Alert kind={result.kind}>{result.text}</Alert>}
        {!state?.email && (
          <TextField label={t.auth.email} type="email" dir="ltr" autoComplete="email" placeholder="name@example.com" required value={email} onChange={(e) => setEmail(e.target.value)} />
        )}
        <CodeField value={code} onChange={setCode} />
        <Button type="submit" size="lg" fullWidth loading={busy} disabled={code.length !== EMAIL_CODE_LENGTH}>
          {busy ? t.auth.checking : t.auth.confirmCode}
        </Button>
      </Form>
      <ResendCode justSent={state?.sent === true} disabled={!email.trim()} onResend={resend} />
    </AuthCard>
  )
}
