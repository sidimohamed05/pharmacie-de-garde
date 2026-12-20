import { House } from 'lucide-react'
import { Link } from 'react-router'
import { Num } from '../components/Numbers'
import { useI18n } from '../i18n/context'
import { homeLinkClass, MessageScreen } from './MessageScreen'

export function NotFound() {
  const { t } = useI18n()
  return (
    <MessageScreen code={<Num value={404} />} title={t.notFound.title} text={t.notFound.text}>
      <Link to="/" className={homeLinkClass}>
        <House size={20} aria-hidden="true" />
        {t.common.backHome}
      </Link>
    </MessageScreen>
  )
}
