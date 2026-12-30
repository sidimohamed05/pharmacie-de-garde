import { CircleCheck, ShieldAlert, ShieldCheck } from 'lucide-react'
import { useEffect, useState, type FormEvent } from 'react'
import { useOutletContext } from 'react-router'
import { Alert, Form, TextField } from '../../components/Form'
import { Button } from '../../components/ui/Button'
import { finishTotpEnrollment, getAdminStatus, startTotpEnrollment, type AdminStatus, type TotpEnrollment } from '../../data'
import { useI18n } from '../../i18n/context'
import { proErrorMessage } from '../../pro/errors'
import { ProPage } from '../../pro/ProPage'

/** Links the authenticator app (TOTP). Once linked, the server asks for the code at every sign-in. */
export default function SecurityPage() {
  const refreshShell = useOutletContext<() => void>()
  const { t } = useI18n()
  const ts = t.admin.security
  const [status, setStatus] = useState<AdminStatus | null>(null)
  const [enrollment, setEnrollment] = useState<TotpEnrollment | null>(null)
  const [code, setCode] = useState('')
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<string | null>(null)
  const [done, setDone] = useState(false)

  const [attempt, setAttempt] = useState(0)
  useEffect(() => {
    let active = true
    getAdminStatus()
      .then((value) => active && setStatus(value))
      .catch((e) => active && setError(proErrorMessage(e, t)))
    return () => {
      active = false
    }
  }, [attempt, t])

  const start = async () => {
    setBusy(true)
    setError(null)
    try {
      setEnrollment(await startTotpEnrollment())
    } catch (e) {
      setError(proErrorMessage(e, t))
    }
    setBusy(false)
  }

  const confirm = async (event: FormEvent) => {
    event.preventDefault()
    if (!enrollment) return
    setBusy(true)
    setError(null)
    try {
      await finishTotpEnrollment(enrollment.factorId, code)
      setEnrollment(null)
      setCode('')
      setDone(true)
      setAttempt((n) => n + 1)
      refreshShell()
    } catch {
      setError(ts.wrong)
      setCode('')
    }
    setBusy(false)
  }

  return (
    <ProPage title={ts.title} subtitle={ts.subtitle} back="/admin/registry">
      {error && <Alert kind="error">{error}</Alert>}
      {done && <Alert kind="success">{ts.done}</Alert>}
      {status && (
        <section className="flex flex-col gap-4 rounded-card bg-white p-5">
          <p className="flex items-start gap-2 font-semibold">
            {status.mfa_enrolled ? (
              <ShieldCheck size={22} aria-hidden="true" className="shrink-0 text-teal-dark" />
            ) : (
              <ShieldAlert size={22} aria-hidden="true" className="shrink-0 text-warn-ink" />
            )}
            {status.mfa_enrolled ? ts.enabled : ts.disabled}
          </p>
          {!status.mfa_enrolled && !enrollment && (
            <Button type="button" onClick={() => void start()} loading={busy}>
              {ts.start}
            </Button>
          )}
          {enrollment && (
            <Form onSubmit={confirm} className="flex flex-col gap-3" aria-label={ts.start}>
              <p className="text-sm">{ts.scan}</p>
              <img src={enrollment.qrCode} alt={ts.qrAlt} className="size-48 self-center rounded-control border border-edge bg-white p-2" />
              <p className="text-sm text-slate">{ts.secret}</p>
              <p dir="ltr" className="rounded-control bg-mist p-3 text-center font-mono text-sm tracking-wider break-all select-all">
                {enrollment.secret}
              </p>
              <TextField label={ts.code} dir="ltr" inputMode="numeric" autoComplete="one-time-code" pattern="[0-9 ]{6,7}" maxLength={7} required value={code} onChange={(e) => setCode(e.target.value)} />
              <Button type="submit" loading={busy}>
                <CircleCheck size={18} aria-hidden="true" />
                {ts.confirm}
              </Button>
            </Form>
          )}
          <p className="text-sm text-slate">{ts.lost}</p>
        </section>
      )}
    </ProPage>
  )
}
