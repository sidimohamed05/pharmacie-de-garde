import { useState, type FormEvent } from 'react'
import { Navigate, useNavigate, useSearchParams } from 'react-router'
import { Alert, Button, TextField } from '../../components/Form'
import { Ltr } from '../../components/Numbers'
import { Template } from '../../components/Template'
import { useI18n } from '../../i18n/context'
import { supabase } from '../../lib/supabase'
import { proErrorMessage } from '../../pro/errors'
import { useMembership } from '../../pro/membership'

export function JoinPharmacy() {
  const { t } = useI18n()
  const navigate = useNavigate()
  const [params] = useSearchParams()
  const { membership, loading } = useMembership()
  // Pre-filled from the WhatsApp share link (/pro/join?code=PH-4821).
  const [code, setCode] = useState(params.get('code') ?? '')
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<string | null>(null)

  if (!loading && membership) return <Navigate to="/pro" replace />

  const submit = async (event: FormEvent) => {
    event.preventDefault()
    setBusy(true)
    setError(null)
    const { error } = await supabase.rpc('join_pharmacy', { p_code: code.trim() })
    setBusy(false)
    if (error) {
      setError(proErrorMessage(error, t))
      return
    }
    navigate('/pro', { replace: true })
  }

  return (
    <main className="mx-auto w-full max-w-md px-4 py-8">
      <form onSubmit={submit} className="flex flex-col gap-4 rounded-lg border border-line bg-surface p-5">
        <h1 className="text-xl font-semibold">{t.pro.joinTitle}</h1>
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
    </main>
  )
}
