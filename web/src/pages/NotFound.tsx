import { Link } from 'react-router'
import { useI18n } from '../i18n/context'

export function NotFound() {
  const { t } = useI18n()
  return (
    <main className="mx-auto flex max-w-3xl flex-col gap-3 px-4 py-8">
      <h1 className="text-xl font-semibold">{t.notFound.title}</h1>
      <Link to="/" className="text-primary underline underline-offset-2">
        {t.common.backHome}
      </Link>
    </main>
  )
}
