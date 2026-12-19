import { CircleCheck } from 'lucide-react'
import { Link, Navigate, useLocation } from 'react-router'
import { Template } from '../../components/Template'
import { useI18n } from '../../i18n/context'
import { JoinCodeCard } from '../../pro/JoinCodeCard'
import { ProPage } from '../../pro/ProPage'

export function PharmacyCreated() {
  const { t } = useI18n()
  const created = useLocation().state as { name?: string; join_code?: string } | null
  if (!created?.join_code || !created.name) return <Navigate to="/pro" replace />

  return (
    <ProPage title={t.pro.createdTitle} icon={CircleCheck} back={null} width="narrow">
      <p className="rounded-card bg-white p-4">
        <Template text={t.pro.createdText} values={{ name: <bdi className="font-medium">{created.name}</bdi> }} />
      </p>
      <JoinCodeCard code={created.join_code} pharmacyName={created.name} large />
      <Link to="/pro" replace className="inline-flex h-11 items-center justify-center rounded-md bg-primary px-4 font-medium text-white hover:bg-primary/90">
        {t.pro.continue}
      </Link>
    </ProPage>
  )
}
