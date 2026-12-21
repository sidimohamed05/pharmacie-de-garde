import { useState, type FormEvent } from 'react'
import { Link, Navigate, useNavigate, useSearchParams } from 'react-router'
import { useAuth } from '../../auth/context'
import { Alert, Button, TextField } from '../../components/Form'
import { Ltr } from '../../components/Numbers'
import { Template } from '../../components/Template'
import { useI18n } from '../../i18n/context'
import { joinPharmacy, signupInfo } from '../../data'
import { proErrorMessage } from '../../pro/errors'
import { ProPage } from '../../pro/ProPage'
import { useMembership } from '../../pro/membership'

export function JoinPharmacy() {
  const { t } = useI18n()
  const navigate = useNavigate()
  const [params] = useSearchParams()
  const { session } = useAuth()
  const { membership, loading, refresh } = useMembership()
  // Pre-filled from the WhatsApp share link (/pro/join?code=PH-4821), kept with the account at sign-up.
  const [code, setCode] = useState(params.get('code') ?? signupInfo(session).joinCode ?? '')
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<string | null>(null)

  if (!loading && membership) return <Navigate to="/pro" replace />

  const submit = async (event: FormEvent) => {
    event.preventDefault()
    setBusy(true)
    setError(null)
    try {
      await joinPharmacy(code.trim())
    } catch (error) {
      setBusy(false)
      setError(proErrorMessage(error, t))
      return
    }
    setBusy(false)
    await refresh()
    navigate('/pro', { replace: true })
  }

  return (
    <ProPage title={t.pro.joinTitle} back={signupInfo(session).role === 'worker' ? null : undefined} width="narrow">
      <form onSubmit={submit} className="flex flex-col gap-4 rounded-card border border-edge bg-white p-5">
        <TextField
          label={t.pro.joinCode}
          dir="ltr"
          autoCapitalize="characters"
          autoComplete="off"
          required
          placeholder="PH-0000"
          className="h-14 w-full rounded-control border border-edge bg-white px-3 text-2xl font-semibold tracking-widest uppercase focus-visible:border-navy focus-visible:outline-2 focus-visible:outline-navy"
          hint={<Template text={t.pro.codeHint} values={{ example: <Ltr>PH-4821</Ltr> }} />}
          value={code}
          onChange={(e) => setCode(e.target.value)}
        />
        {error && <Alert kind="error">{error}</Alert>}
        <Button type="submit" loading={busy} loadingLabel={t.pro.joining}>
          {t.pro.joinSubmit}
        </Button>
      </form>
      <Link to="/pro/create" className="self-center text-sm font-semibold text-teal-dark hover:underline">
        {t.pro.joinInsteadCreate}
      </Link>
      <Link to="/pro/settings" className="self-center text-sm font-semibold text-teal-dark hover:underline">
        {t.proNav.settings}
      </Link>
    </ProPage>
  )
}
