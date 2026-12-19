import { useState, type FormEvent } from 'react'
import { Navigate, useNavigate, useSearchParams } from 'react-router'
import { Alert, Button, TextField } from '../../components/Form'
import { Ltr } from '../../components/Numbers'
import { Template } from '../../components/Template'
import { useI18n } from '../../i18n/context'
import { joinPharmacy } from '../../data'
import { proErrorMessage } from '../../pro/errors'
import { ProPage } from '../../pro/ProPage'
import { useMembership } from '../../pro/membership'

export function JoinPharmacy() {
  const { t } = useI18n()
  const navigate = useNavigate()
  const [params] = useSearchParams()
  const { membership, loading, refresh } = useMembership()
  // Pre-filled from the WhatsApp share link (/pro/join?code=PH-4821).
  const [code, setCode] = useState(params.get('code') ?? '')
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
    <ProPage title={t.pro.joinTitle} width="narrow">
      <form onSubmit={submit} className="flex flex-col gap-4 rounded-lg border border-line bg-surface p-5">
        <TextField
          label={t.pro.joinCode}
          dir="ltr"
          autoCapitalize="characters"
          autoComplete="off"
          required
          placeholder="PH-0000"
          className="h-14 w-full rounded-md border border-line bg-surface px-3 text-2xl font-semibold tracking-widest uppercase focus-visible:border-primary focus-visible:outline-2 focus-visible:outline-primary"
          hint={<Template text={t.pro.codeHint} values={{ example: <Ltr>PH-4821</Ltr> }} />}
          value={code}
          onChange={(e) => setCode(e.target.value)}
        />
        {error && <Alert kind="error">{error}</Alert>}
        <Button type="submit" loading={busy} loadingLabel={t.pro.joining}>
          {t.pro.joinSubmit}
        </Button>
      </form>
    </ProPage>
  )
}
