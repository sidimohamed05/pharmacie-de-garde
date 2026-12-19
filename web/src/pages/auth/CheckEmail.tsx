import { MailCheck } from 'lucide-react'
import { useState } from 'react'
import { Link, useLocation } from 'react-router'
import { redirectUrl } from '../../auth/context'
import { authErrorMessage } from '../../auth/errors'
import { Alert } from '../../components/Form'
import { Ltr } from '../../components/Numbers'
import { Template } from '../../components/Template'
import { Button } from '../../components/ui/Button'
import { resendConfirmation } from '../../data'
import { useI18n } from '../../i18n/context'
import { AuthCard } from './AuthCard'
import { linkClass } from './styles'

export function CheckEmail() {
  const { t } = useI18n()
  const email = (useLocation().state as { email?: string } | null)?.email ?? ''
  const [busy, setBusy] = useState(false)
  const [result, setResult] = useState<{ kind: 'success' | 'error'; text: string } | null>(null)

  const resend = async () => {
    setBusy(true)
    setResult(null)
    try {
      await resendConfirmation(email, redirectUrl('/pro'))
      setResult({ kind: 'success', text: t.auth.resent })
    } catch (e) {
      setResult({ kind: 'error', text: authErrorMessage(e, t) })
    } finally {
      setBusy(false)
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
          {email && (
            <p>
              <Template text={t.auth.checkEmailText} values={{ email: <Ltr className="font-semibold">{email}</Ltr> }} />
            </p>
          )}
          <p className="text-sm text-slate">{t.auth.checkEmailHelp}</p>
        </div>
      </div>
      {result && <Alert kind={result.kind}>{result.text}</Alert>}
      {email && (
        <Button variant="soft" fullWidth onClick={resend} loading={busy}>
          {busy ? t.auth.resending : t.auth.resend}
        </Button>
      )}
    </AuthCard>
  )
}
