import { CreditCard, LoaderCircle } from 'lucide-react'
import { Navigate } from 'react-router'
import { Alert } from '../../components/Form'
import { Button } from '../../components/ui/Button'
import { useI18n } from '../../i18n/context'
import { useMembership, type Membership } from '../../pro/membership'
import { ProPage } from '../../pro/ProPage'
import { useSubscription } from '../../pro/subscription'
import { SubscriptionPanel } from '../../pro/SubscriptionPanel'

/** State and renewal. `onContinue`: shown by /pro when the subscription has ended; the data stays one tap away. */
export function SubscriptionView({ membership, onContinue }: { membership: Membership; onContinue?: () => void }) {
  const { t } = useI18n()
  const subscription = useSubscription(membership.pharmacy_id)
  const s = subscription.state === 'ok' ? subscription.data : null
  return (
    <ProPage
      title={s?.status === 'expired' ? t.subscription.renewTitle : t.subscription.yourTitle}
      subtitle={<bdi>{membership.pharmacy.name}</bdi>}
      icon={CreditCard}
      back={onContinue ? null : '/pro/settings'}
      trail={onContinue ? undefined : [{ label: t.proNav.home, to: '/pro' }, { label: t.proNav.settings, to: '/pro/settings' }]}
      width="narrow"
    >
      {subscription.state === 'loading' && (
        <p role="status" className="inline-flex items-center gap-2 text-slate">
          <LoaderCircle size={18} aria-hidden="true" className="motion-safe:animate-spin" />
          {t.common.loading}
        </p>
      )}
      {(subscription.state === 'error' || (subscription.state === 'ok' && !s)) && <Alert kind="error">{t.subscription.loadError}</Alert>}
      {s && <SubscriptionPanel s={s} membership={membership} onActivated={() => void subscription.reload()} />}
      {onContinue && (
        <Button variant="ghost" onClick={onContinue}>
          {t.subscription.seeData}
        </Button>
      )}
    </ProPage>
  )
}

export function SubscriptionPage() {
  const { membership, loading } = useMembership()
  if (loading) return null
  if (!membership || membership.status !== 'active') return <Navigate to="/pro" replace />
  return <SubscriptionView membership={membership} />
}
