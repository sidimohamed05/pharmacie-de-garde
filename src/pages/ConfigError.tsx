import { TriangleAlert } from 'lucide-react'
import { LanguageSwitcher } from '../components/LanguageSwitcher'
import { useI18n } from '../i18n/context'

export function ConfigError({ message }: { message: string }) {
  const { t } = useI18n()
  return (
    <main className="mx-auto flex max-w-xl flex-col gap-4 p-4">
      <div className="flex justify-end">
        <LanguageSwitcher />
      </div>
      <section className="rounded-lg border border-line bg-surface p-4">
        <h1 className="flex items-center gap-2 font-semibold text-warning">
          <TriangleAlert size={18} aria-hidden="true" />
          {t.config.title}
        </h1>
        <p className="mt-2 text-sm">{t.config.help}</p>
        <pre dir="ltr" className="mt-3 overflow-x-auto rounded-md border border-line bg-bg p-3 text-start text-xs whitespace-pre-wrap">
          {message}
        </pre>
      </section>
    </main>
  )
}
