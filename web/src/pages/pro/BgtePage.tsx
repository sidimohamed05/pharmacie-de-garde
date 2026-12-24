import { RefreshCw } from 'lucide-react'
import { Navigate } from 'react-router'
import { isManagerRole } from '../../data'
import { useI18n } from '../../i18n/context'
import { BgteSync } from '../../pro/bgte/BgteSync'
import { useMembership } from '../../pro/membership'
import { ProPage } from '../../pro/ProPage'

/** Stock → « BGTE synchronisation » (046): the owner and the co-owner upload the latest export of the BGTE software. */
export default function BgtePage() {
  const { t } = useI18n()
  const { membership, loading } = useMembership()
  if (loading) return null
  if (!membership || membership.status !== 'active' || !isManagerRole(membership.role)) return <Navigate to="/pro/stock" replace />
  return (
    <ProPage title={t.bgte.title} subtitle={<bdi>{membership.pharmacy.name}</bdi>} icon={RefreshCw} back="/pro/stock" width="narrow">
      <BgteSync key={membership.pharmacy.id} pharmacyId={membership.pharmacy.id} pharmacyName={membership.pharmacy.name} />
    </ProPage>
  )
}
