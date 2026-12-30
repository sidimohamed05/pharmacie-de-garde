import { RefreshCw } from 'lucide-react'
import { Navigate } from 'react-router'
import { isManagerRole } from '../../data'
import { useI18n } from '../../i18n/context'
import { useMembership } from '../../pro/membership'
import { GtiSync } from '../../pro/parties/GtiSync'
import { ProPage } from '../../pro/ProPage'

/** /pro/money/import — the invoices of GTI (owner / co-owner). */
export default function GtiPage() {
  const { t } = useI18n()
  const { membership, loading } = useMembership()
  if (loading) return null
  if (!membership || membership.status !== 'active' || !isManagerRole(membership.role)) return <Navigate to="/pro" replace />
  return (
    <ProPage title={t.parties.gti.title} subtitle={<bdi>{membership.pharmacy.name}</bdi>} icon={RefreshCw} back="/pro/money">
      <GtiSync key={membership.pharmacy_id} pharmacyId={membership.pharmacy_id} />
    </ProPage>
  )
}
