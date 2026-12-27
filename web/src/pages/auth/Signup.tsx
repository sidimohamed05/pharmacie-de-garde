import { CircleAlert, Eye, KeyRound, LogIn, Store, UserRound } from 'lucide-react'
import { useState, type FormEvent } from 'react'
import { Link, Navigate, useLocation, useNavigate, useSearchParams } from 'react-router'
import { redirectUrl, useAuth } from '../../auth/context'
import { MIN_PASSWORD_LENGTH, authErrorMessage } from '../../auth/errors'
import { Alert, Form, PasswordField, PhoneField, SelectField, TextField } from '../../components/Form'
import { Ltr } from '../../components/Numbers'
import { Plural, Template } from '../../components/Template'
import { Button } from '../../components/ui/Button'
import { signUp, type AccountKind, type SignupRole } from '../../data'
import { useI18n } from '../../i18n/context'
import { toE164 } from '../../lib/phone'
import { QUARTIERS } from '../../lib/quartiers'
import { AuthCard } from './AuthCard'
import { linkClass } from './styles'

const takenButton = (tone: 'dark' | 'light') =>
  `inline-flex min-h-11 items-center justify-center gap-1.5 rounded-control px-3 text-center text-sm font-semibold focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-teal ${
    tone === 'dark' ? 'bg-navy text-white' : 'border border-edge bg-white text-navy'
  }`

/** Code of an invitation link (/pro/join?code=…) the person came from, through /login. */
function invitationCode(from: string | undefined): string | null {
  if (!from?.startsWith('/pro/join')) return null
  return new URLSearchParams(from.split('?')[1] ?? '').get('code')
}

/**
 * New pharmacist account. The owner also gives the pharmacy's name, district and phone here: they are
 * kept with the account and never asked again (/pro/create then asks only for the location).
 */
export function Signup() {
  const { t } = useI18n()
  const { session, loading: authLoading } = useAuth()
  const navigate = useNavigate()
  const from = (useLocation().state as { from?: string } | null)?.from
  const joinCode = invitationCode(from)
  const [params] = useSearchParams()
  // The account kind is chosen here and never changes (044). An invitation link is always a pharmacist's.
  const [kind, setKind] = useState<AccountKind>(params.get('as') === 'viewer' && !joinCode ? 'viewer' : 'pharmacist')
  const viewer = kind === 'viewer'

  const [role, setRole] = useState<SignupRole>(from?.startsWith('/pro/join') ? 'worker' : 'owner')
  const [pharmacyName, setPharmacyName] = useState('')
  const [quartier, setQuartier] = useState('')
  const [phone, setPhone] = useState('')
  // The owner's own number: the pharmacy's one unless unticked (nothing typed twice).
  const [samePhone, setSamePhone] = useState(true)
  const [myPhone, setMyPhone] = useState('')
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
      const { signedIn, alreadyRegistered } = await signUp({
        fullName: fullName.trim(),
        email: cleanEmail,
        password,
        redirectTo: redirectUrl('/pro'),
        accountKind: kind,
        ...(viewer ? {} : { role, pharmacy: { name: pharmacyName.trim(), quartier, phone }, joinCode }),
        phone: toE164(!viewer && role === 'owner' && samePhone ? phone : myPhone),
      })
      if (alreadyRegistered) {
        setTaken(cleanEmail)
        setBusy(false)
        return
      }
      // Email confirmation disabled in the project: the user is already signed in.
      if (signedIn) navigate('/pro', { replace: true })
      else navigate('/check-email', { state: { email: cleanEmail, sent: true } })
    } catch (e) {
      setError(authErrorMessage(e, t))
      setBusy(false)
    }
  }

  return (
    <AuthCard
      title={viewer ? t.viewer.auth.signupTitle : t.auth.signupTitle}
      space={viewer ? t.viewer.auth.space : undefined}
      footer={
        <>
          <p>
            {t.auth.haveAccount}{' '}
            <Link to="/login" className={linkClass}>
              {t.auth.login}
            </Link>
          </p>
          <p>
            <Link to="/privacy" className={linkClass}>
              {t.privacy.title}
            </Link>
          </p>
        </>
      }
    >
      <Form onSubmit={submit} className="flex flex-col gap-3.5">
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
        {!joinCode && (
          <fieldset className="flex flex-col gap-2">
            <legend className="mb-2 text-sm font-medium">{t.viewer.auth.kindQuestion}</legend>
            <div className="grid grid-cols-2 gap-2">
              {(
                [
                  ['pharmacist', Store, t.viewer.start.pharmacist],
                  ['viewer', Eye, t.viewer.start.viewer],
                ] as const
              ).map(([value, Icon, label]) => (
                <label
                  key={value}
                  className={`flex min-h-12 cursor-pointer items-center gap-2 rounded-control border px-3 py-2 text-sm font-semibold has-focus-visible:outline-2 has-focus-visible:outline-teal ${
                    kind === value ? 'border-navy bg-navy text-white' : 'border-edge bg-white text-navy'
                  }`}
                >
                  <input type="radio" name="kind" value={value} checked={kind === value} onChange={() => setKind(value)} className="sr-only" />
                  <Icon size={18} aria-hidden="true" className="shrink-0" />
                  {label}
                </label>
              ))}
            </div>
            <p className="text-xs text-slate">{viewer ? t.viewer.auth.viewerNote : t.viewer.auth.kindLocked}</p>
          </fieldset>
        )}
        {!viewer && (
        <fieldset className="flex flex-col gap-2">
          <legend className="mb-2 text-sm font-medium">{t.auth.roleQuestion}</legend>
          <div className="grid grid-cols-2 gap-2">
            {(
              [
                ['owner', Store, t.auth.roleOwner],
                ['worker', UserRound, t.auth.roleWorker],
              ] as const
            ).map(([value, Icon, label]) => (
              <label
                key={value}
                className={`flex min-h-12 cursor-pointer items-center gap-2 rounded-control border px-3 py-2 text-sm font-semibold has-focus-visible:outline-2 has-focus-visible:outline-teal ${
                  role === value ? 'border-navy bg-navy text-white' : 'border-edge bg-white text-navy'
                }`}
              >
                <input type="radio" name="role" value={value} checked={role === value} onChange={() => setRole(value)} className="sr-only" />
                <Icon size={18} aria-hidden="true" className="shrink-0" />
                {label}
              </label>
            ))}
          </div>
        </fieldset>
        )}
        {!viewer && role === 'owner' && (
          <>
            <TextField label={t.auth.pharmacyName} required minLength={2} maxLength={120} value={pharmacyName} onChange={(e) => setPharmacyName(e.target.value)} />
            <SelectField
              label={t.pro.quartier}
              placeholder={t.pro.chooseQuartier}
              required
              value={quartier}
              onChange={(e) => setQuartier(e.target.value)}
              options={QUARTIERS.map((q) => ({ value: q, label: t.quartiers[q] }))}
            />
            <PhoneField
              label={t.auth.pharmacyPhone}
              required
              hint={<Template text={t.pro.phoneHint} values={{ prefix: <Ltr>+222</Ltr> }} />}
              value={phone}
              onChange={setPhone}
            />
          </>
        )}
        <TextField
          label={!viewer && role === 'owner' ? t.auth.ownerName : t.auth.yourName}
          autoComplete="name"
          required
          minLength={2}
          value={fullName}
          onChange={(e) => setFullName(e.target.value)}
        />
        {!viewer && role === 'owner' && (
          <label className="inline-flex items-center gap-2 text-sm">
            <input type="checkbox" checked={samePhone} onChange={(e) => setSamePhone(e.target.checked)} className="size-4 accent-navy" />
            {t.auth.samePhone}
          </label>
        )}
        {(viewer || role === 'worker' || !samePhone) && (
          <PhoneField label={t.auth.yourPhone} required hint={t.auth.yourPhoneHint} value={myPhone} onChange={setMyPhone} />
        )}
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
      </Form>
    </AuthCard>
  )
}
