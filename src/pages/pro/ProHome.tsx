import { LogOut } from 'lucide-react'
import { useEffect, useState } from 'react'
import { useNavigate } from 'react-router'
import { useAuth } from '../../auth/context'
import { Button } from '../../components/Form'
import { Template } from '../../components/Template'
import { useI18n } from '../../i18n/context'
import { supabase } from '../../lib/supabase'

export function ProHome() {
  const { t } = useI18n()
  const { user } = useAuth()
  const navigate = useNavigate()
  const [fullName, setFullName] = useState<string | null>(null)
  const [busy, setBusy] = useState(false)

  // Name from public.profiles (created by the auth trigger, readable by its owner through RLS).
  useEffect(() => {
    if (!user) return
    supabase
      .from('profiles')
      .select('full_name')
      .eq('id', user.id)
      .maybeSingle()
      .then(({ data, error }) => {
        if (error) console.error('[profile]', error)
        setFullName(data?.full_name ?? null)
      })
  }, [user])

  const name = fullName ?? (user?.user_metadata?.full_name as string | undefined) ?? user?.email ?? ''

  const signOut = async () => {
    setBusy(true)
    await supabase.auth.signOut()
    navigate('/login', { replace: true })
  }

  return (
    <main className="mx-auto flex max-w-3xl flex-col gap-4 px-4 py-8">
      <h1 className="text-xl font-semibold">
        <Template text={t.pro.hello} values={{ name: <bdi>{name}</bdi> }} />
      </h1>
      <p className="text-fg-muted">{t.pro.soon}</p>
      <div>
        <Button variant="secondary" onClick={signOut} loading={busy} loadingLabel={t.pro.signingOut}>
          <LogOut size={18} aria-hidden="true" />
          {t.pro.signOut}
        </Button>
      </div>
    </main>
  )
}
