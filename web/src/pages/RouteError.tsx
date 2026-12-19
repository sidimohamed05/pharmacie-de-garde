import { isRouteErrorResponse, useRouteError } from 'react-router'
import { Alert } from '../components/Form'
import { useI18n } from '../i18n/context'

export function RouteError() {
  const { t } = useI18n()
  const error = useRouteError()
  console.error('[route]', error)
  const notFound = isRouteErrorResponse(error) && error.status === 404
  return (
    <main className="mx-auto flex max-w-3xl flex-col gap-3 px-4 py-8">
      <Alert kind="error">{notFound ? t.notFound.title : t.auth.errors.unknown}</Alert>
      <a href="/" className="text-primary underline underline-offset-2">
        {t.common.backHome}
      </a>
    </main>
  )
}
