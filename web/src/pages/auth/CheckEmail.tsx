import { MailCheck } from 'lucide-react'
import { useState } from 'react'
import { Link, useLocation } from 'react-router'
import { redirectUrl } from '../../auth/context'
import { authErrorMessage } from '../../auth/errors'
import { Alert, Button } from '../../components/Form'
import { Ltr } from '../../components/Numbers'
import { Template } from '../../components/Template'
import { useI18n } from '../../i18n/context'
import { supabase } from '../../lib/supabase'
import { AuthCard, AuthLinks } from './AuthCard'
import { linkClass } from './styles'

export function CheckEmail() {
  const { t } = useI18n()
  const email = (useLocation().state as { email?: string } | null)?.email ?? ''
  const [busy, setBusy] = useState(false)
  const [result, setResult] = useState<{ kind: 'success' | 'error'; text: string } | null>(null)

  const resend = async () => {
    setBusy(true)
    setResult(null)
    const { error } = await supabase.auth.resend({
      type: 'signup',
      email,
      options: { emailRedirectTo: redirectUrl('/pro') },
    })
    setBusy(false)
    setResult(error ? { kind: 'error', text: authErrorMessage(error, t) } : { kind: 'success', text: t.auth.resent })
  }

  return (
    <AuthCard title={t.auth.checkEmailTitle}>
      <div className="flex items-start gap-3">
        <MailCheck size={24} aria-hidden="true" className="mt-0.5 shrink-0 text-accent" />
        <div className="flex flex-col gap-2">
          {email && (
            <p>
              <Template text={t.auth.checkEmailText} values={{ email: <Ltr className="font-medium">{email}</Ltr> }} />
            </p>
          )}
          <p className="text-sm text-fg-muted">{t.auth.checkEmailHelp}</p>
        </div>
      </div>
      {result && <Alert kind={result.kind}>{result.text}</Alert>}
      {email && (
        <Button variant="secondary" onClick={resend} loading={busy} loadingLabel={t.auth.resending}>
          {t.auth.resend}
        </Button>
      )}
      <AuthLinks>
        <Link to="/login" className={linkClass}>
          {t.auth.login}
        </Link>
      </AuthLinks>
    </AuthCard>
  )
}
