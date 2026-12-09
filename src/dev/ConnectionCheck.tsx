import { CircleCheck, CircleX, LoaderCircle, RotateCcw } from 'lucide-react'
import { useCallback, useEffect, useState } from 'react'
import { LanguageSwitcher } from '../components/LanguageSwitcher'
import { Ltr, Num } from '../components/Numbers'
import { useI18n } from '../i18n/context'
import { SUPABASE_URL, checkConnection, type ConnectionCheck as Result } from '../lib/supabase'

export default function ConnectionCheck() {
  const { t } = useI18n()
  const [result, setResult] = useState<Result | null>(null)

  const run = useCallback(() => {
    setResult(null)
    checkConnection().then((r) => {
      console.info('[supabase] connection check', r)
      setResult(r)
    })
  }, [])

  useEffect(() => {
    checkConnection().then(setResult)
  }, [])

  return (
    <main className="mx-auto flex max-w-xl flex-col gap-4 p-4">
      <header className="flex items-center justify-between gap-3">
        <h1 className="text-lg font-semibold text-primary">{t.connection.title}</h1>
        <LanguageSwitcher />
      </header>

      <section className="rounded-lg border border-line bg-surface p-4 text-sm">
        <dl className="grid grid-cols-[auto_1fr] gap-x-6 gap-y-2">
          <dt className="text-fg-muted">{t.connection.project}</dt>
          <dd>
            <Ltr>{SUPABASE_URL.replace(/^https:\/\//, '')}</Ltr>
          </dd>

          <dt className="text-fg-muted">{t.connection.status}</dt>
          <dd>
            {!result ? (
              <span className="inline-flex items-center gap-1.5 text-fg-muted">
                <LoaderCircle size={16} aria-hidden="true" className="motion-safe:animate-spin" />
                {t.connection.checking}
              </span>
            ) : result.ok ? (
              <span className="inline-flex items-center gap-1.5 font-medium text-open">
                <CircleCheck size={16} aria-hidden="true" />
                {t.connection.ok}
              </span>
            ) : (
              <span className="inline-flex items-center gap-1.5 font-medium text-closed">
                <CircleX size={16} aria-hidden="true" />
                {t.connection.failed}
                {result.status !== null && (
                  <>
                    {' '}
                    (<Num value={result.status} options={{ useGrouping: false }} />)
                  </>
                )}
              </span>
            )}
          </dd>

          {result && (
            <>
              <dt className="text-fg-muted">{t.connection.time}</dt>
              <dd>
                <Num value={result.ms} options={{ maximumFractionDigits: 0 }} /> {t.face.ms}
              </dd>
            </>
          )}

          {result?.ok && (
            <>
              <dt className="text-fg-muted">{t.connection.emailAuth}</dt>
              <dd>{result.emailEnabled ? t.connection.enabled : t.connection.disabled}</dd>
            </>
          )}
        </dl>

        {result && !result.ok && (
          <pre dir="ltr" className="mt-3 overflow-x-auto rounded-md border border-line bg-bg p-3 text-start text-xs whitespace-pre-wrap">
            {result.message}
          </pre>
        )}

        <button
          type="button"
          onClick={run}
          className="mt-4 inline-flex items-center gap-2 rounded-md border border-line px-3 py-2 font-medium hover:border-accent hover:bg-accent-soft"
        >
          <RotateCcw size={16} aria-hidden="true" />
          {t.connection.retry}
        </button>
      </section>
    </main>
  )
}
