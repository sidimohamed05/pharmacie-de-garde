import { useI18n } from '../i18n/context'

export function CitizenHome() {
  const { t } = useI18n()
  return (
    <main className="mx-auto flex max-w-3xl flex-col gap-2 px-4 py-8">
      <h1 className="text-xl font-semibold">{t.citizen.title}</h1>
      <p className="text-fg-muted">{t.citizen.soon}</p>
    </main>
  )
}
