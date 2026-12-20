import { House, RotateCw } from 'lucide-react'
import { isRouteErrorResponse, useRouteError } from 'react-router'
import { useI18n } from '../i18n/context'
import { homeLinkClass, MessageScreen } from './MessageScreen'
import { NotFound } from './NotFound'

/** A page crashed. Plain <a>: a full reload also recovers from a file missing after a new deploy. */
export function RouteError() {
  const { t } = useI18n()
  const error = useRouteError()
  if (isRouteErrorResponse(error) && error.status === 404) return <NotFound />
  console.error('[route]', error)
  // Most often a page's file that could not be downloaded.
  const offline = !navigator.onLine
  return (
    <MessageScreen title={offline ? t.crash.offlineTitle : t.crash.title} text={offline ? t.crash.offlineText : t.crash.text}>
      <button type="button" onClick={() => window.location.reload()} className={homeLinkClass}>
        <RotateCw size={20} aria-hidden="true" />
        {t.crash.reload}
      </button>
      <a
        href="/"
        className="inline-flex h-12 items-center justify-center gap-2 rounded-button border border-white/25 font-semibold text-white hover:bg-white/10 focus-visible:outline-2 focus-visible:outline-lime"
      >
        <House size={18} aria-hidden="true" />
        {t.common.backHome}
      </a>
    </MessageScreen>
  )
}
