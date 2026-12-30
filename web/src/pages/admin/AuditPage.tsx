import { ScrollText } from 'lucide-react'
import { Journal } from '../../admin/AdminJournal'
import { useI18n } from '../../i18n/context'
import { ProPage } from '../../pro/ProPage'

/** Supervisor: the audit journal (private.admin_log): who did what, on what, when. */
export default function AuditPage() {
  const { t } = useI18n()
  return (
    <ProPage title={t.adminPanel.audit} icon={ScrollText} back="/admin">
      <Journal version={0} open />
    </ProPage>
  )
}
