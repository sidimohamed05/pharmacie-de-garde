import { RefreshCw } from 'lucide-react'
import { useLocation, useParams } from 'react-router'
import { useI18n } from '../../i18n/context'
import { BgteSync } from '../../pro/bgte/BgteSync'
import { ProPage } from '../../pro/ProPage'

/** Supervisor: uploads the BGTE export on behalf of a pharmacy (046). The server checks the supervisor session again. */
export default function AdminBgtePage() {
  const { t } = useI18n()
  const { id } = useParams()
  const state = useLocation().state as { name?: string } | null
  if (!id) return null
  return (
    <ProPage title={t.pro.import.title} subtitle={<bdi>{state?.name ?? id}</bdi>} icon={RefreshCw} back="/admin/pharmacies" width="narrow">
      <BgteSync key={id} pharmacyId={id} pharmacyName={state?.name ?? id} onBehalf />
    </ProPage>
  )
}
