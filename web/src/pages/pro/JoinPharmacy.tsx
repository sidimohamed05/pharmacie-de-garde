import { useEffect, useState, type FormEvent } from 'react'
import { Link, Navigate, useNavigate, useSearchParams } from 'react-router'
import { useAuth } from '../../auth/context'
import { Alert, Button, Form, PhoneField, TextField } from '../../components/Form'
import { Ltr } from '../../components/Numbers'
import { Template } from '../../components/Template'
import { useI18n } from '../../i18n/context'
import { getMyPhone, joinPharmacy, setMyPhone, signupInfo } from '../../data'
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
  // The owner sees the requester's number (030). Accounts made before it give it here, once.
  const [phoneMissing, setPhoneMissing] = useState(false)
  const [phone, setPhone] = useState('')

  useEffect(() => {
    getMyPhone()
      .then((known) => setPhoneMissing(!known))
      .catch(() => undefined) // logged by the data layer; never blocks joining
  }, [])

  if (!loading && membership && params.get('another') !== '1') return <Navigate to="/pro" replace />

  const submit = async (event: FormEvent) => {
    event.preventDefault()
    setBusy(true)
    setError(null)
    try {
      if (phoneMissing) {
        await setMyPhone(phone)
        setPhoneMissing(false)
      }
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
      <Form onSubmit={submit} className="flex flex-col gap-4 rounded-card border border-edge bg-white p-5">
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
        {phoneMissing && (
          <PhoneField label={t.pro.myPhoneLabel} required hint={t.pro.myPhoneHint} value={phone} onChange={setPhone} />
        )}
        {error && <Alert kind="error">{error}</Alert>}
        <Button type="submit" loading={busy} loadingLabel={t.pro.joining}>
          {t.pro.joinSubmit}
        </Button>
      </Form>
      <Link to="/pro/create" className="self-center text-sm font-semibold text-teal-dark hover:underline">
        {t.pro.joinInsteadCreate}
      </Link>
      <Link to="/pro/settings" className="self-center text-sm font-semibold text-teal-dark hover:underline">
        {t.proNav.settings}
      </Link>
    </ProPage>
  )
}
