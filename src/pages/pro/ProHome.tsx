import { BriefcaseMedical, Clock, KeyRound, LoaderCircle, LogOut, Store, type LucideIcon } from 'lucide-react'
import { useEffect, useState } from 'react'
import { Link, useNavigate } from 'react-router'
import { useAuth } from '../../auth/context'
import { Alert, Button } from '../../components/Form'
import { Phone } from '../../components/Numbers'
import { Template } from '../../components/Template'
import { useI18n } from '../../i18n/context'
import { isQuartier } from '../../lib/quartiers'
import { supabase } from '../../lib/supabase'
import { proErrorMessage } from '../../pro/errors'
import { JoinCodeCard } from '../../pro/JoinCodeCard'
import { MembersPanel } from '../../pro/MembersPanel'
import { useMembership, type Membership } from '../../pro/membership'

function useDisplayName(): string {
  const { user } = useAuth()
  const [fullName, setFullName] = useState<string | null>(null)
  useEffect(() => {
    if (!user) return
    supabase
      .from('profiles')
      .select('full_name')
      .eq('id', user.id)
      .maybeSingle()
      .then(({ data }) => setFullName(data?.full_name ?? null))
  }, [user])
  return fullName ?? (user?.user_metadata?.full_name as string | undefined) ?? user?.email ?? ''
}

function SignOutButton() {
  const { t } = useI18n()
  const navigate = useNavigate()
  const [busy, setBusy] = useState(false)
  return (
    <Button
      variant="secondary"
      loading={busy}
      loadingLabel={t.pro.signingOut}
      onClick={async () => {
        setBusy(true)
        await supabase.auth.signOut()
        navigate('/login', { replace: true })
      }}
    >
      <LogOut size={18} aria-hidden="true" />
      {t.pro.signOut}
    </Button>
  )
}

function ChoiceCard({ to, icon: Icon, title, text }: { to: string; icon: LucideIcon; title: string; text: string }) {
  return (
    <Link
      to={to}
      className="flex items-start gap-4 rounded-lg border border-line bg-surface p-5 hover:border-accent hover:bg-accent-soft focus-visible:outline-2 focus-visible:outline-primary"
    >
      <span className="flex size-11 shrink-0 items-center justify-center rounded-md border border-line bg-accent-soft">
        <Icon size={22} aria-hidden="true" className="text-primary" />
      </span>
      <span className="flex flex-col gap-1">
        <span className="text-lg font-semibold">{title}</span>
        <span className="text-fg-muted">{text}</span>
      </span>
    </Link>
  )
}

function Onboarding() {
  const { t } = useI18n()
  return (
    <>
      <p className="text-fg-muted">{t.pro.onboardingText}</p>
      <div className="grid gap-3 md:grid-cols-2">
        <ChoiceCard to="/pro/create" icon={Store} title={t.pro.ownerCardTitle} text={t.pro.ownerCardText} />
        <ChoiceCard to="/pro/join" icon={KeyRound} title={t.pro.workerCardTitle} text={t.pro.workerCardText} />
      </div>
    </>
  )
}

function Pending({ membership, onCancelled }: { membership: Membership; onCancelled: () => void }) {
  const { t } = useI18n()
  const { user } = useAuth()
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<string | null>(null)

  const cancel = async () => {
    setBusy(true)
    setError(null)
    // RLS lets a worker delete their own membership row.
    const { error } = await supabase
      .from('pharmacy_members')
      .delete()
      .eq('pharmacy_id', membership.pharmacy_id)
      .eq('user_id', user!.id)
    setBusy(false)
    if (error) setError(proErrorMessage(error, t))
    else onCancelled()
  }

  return (
    <section className="flex flex-col gap-4 rounded-lg border border-line bg-surface p-5">
      <h2 className="inline-flex items-center gap-2 text-lg font-semibold text-warning">
        <Clock size={20} aria-hidden="true" />
        {t.pro.pendingTitle}
      </h2>
      <p>
        <Template text={t.pro.pendingText} values={{ name: <bdi className="font-medium">{membership.pharmacy.name}</bdi> }} />
      </p>
      <p className="inline-flex items-center gap-2 text-sm text-fg-muted">
        <LoaderCircle size={16} aria-hidden="true" className="motion-safe:animate-spin" />
        {t.common.loading}
      </p>
      {error && <Alert kind="error">{error}</Alert>}
      <div>
        <Button variant="secondary" onClick={cancel} loading={busy} loadingLabel={t.pro.cancelling}>
          {t.pro.cancelRequest}
        </Button>
      </div>
    </section>
  )
}

function Dashboard({ membership }: { membership: Membership }) {
  const { t } = useI18n()
  const { pharmacy } = membership
  const isOwner = membership.role === 'owner'
  const [code, setCode] = useState<string | null>(null)

  useEffect(() => {
    if (!isOwner) return
    // join_code is hidden from table reads; the owner gets it through an RPC.
    supabase.rpc('get_join_code', { p_pharmacy_id: membership.pharmacy_id }).then(({ data, error }) => {
      if (error) console.error('[join-code]', error)
      setCode((data as string | null) ?? null)
    })
  }, [isOwner, membership.pharmacy_id])

  return (
    <>
      <section className="flex flex-col gap-2 rounded-lg border border-line bg-surface p-5">
        <h2 className="inline-flex items-center gap-2 text-lg font-semibold">
          <BriefcaseMedical size={20} aria-hidden="true" className="text-primary" />
          <bdi>{pharmacy.name}</bdi>
        </h2>
        <dl className="grid grid-cols-[auto_1fr] gap-x-6 gap-y-1 text-sm">
          <dt className="text-fg-muted">{t.pro.yourRole}</dt>
          <dd className="font-medium">{isOwner ? t.pro.roleOwner : t.pro.roleWorker}</dd>
          {isQuartier(pharmacy.quartier) && (
            <>
              <dt className="text-fg-muted">{t.pro.quartier}</dt>
              <dd>{t.quartiers[pharmacy.quartier]}</dd>
            </>
          )}
          {pharmacy.phone && (
            <>
              <dt className="text-fg-muted">{t.pro.phone}</dt>
              <dd>
                <Phone value={pharmacy.phone} />
              </dd>
            </>
          )}
        </dl>
        <p className="mt-2 text-sm text-fg-muted">{t.pro.dashboardSoon}</p>
      </section>
      {isOwner && code && <JoinCodeCard code={code} pharmacyName={pharmacy.name} />}
      {isOwner && <MembersPanel pharmacyId={membership.pharmacy_id} />}
    </>
  )
}

export function ProHome() {
  const { t } = useI18n()
  const name = useDisplayName()
  const { membership, loading, refresh } = useMembership()

  return (
    <main className="mx-auto flex max-w-3xl flex-col gap-4 px-4 py-8">
      <h1 className="text-xl font-semibold">
        <Template text={t.pro.hello} values={{ name: <bdi>{name}</bdi> }} />
      </h1>
      {loading ? (
        <p className="inline-flex items-center gap-2 text-fg-muted">
          <LoaderCircle size={18} aria-hidden="true" className="motion-safe:animate-spin" />
          {t.common.loading}
        </p>
      ) : !membership ? (
        <Onboarding />
      ) : membership.status === 'pending' ? (
        <Pending membership={membership} onCancelled={refresh} />
      ) : (
        <Dashboard membership={membership} />
      )}
      <div className="border-t border-line pt-4">
        <SignOutButton />
      </div>
    </main>
  )
}
