import { LANGS, useI18n, type Lang } from '../i18n/context'

const SHORT_LABEL: Record<Lang, string> = { ar: 'ع', fr: 'FR', en: 'EN' }

export function LanguageSwitcher() {
  const { lang, t, setLang } = useI18n()

  return (
    <div
      role="group"
      aria-label={t.language.label}
      className="inline-flex overflow-hidden rounded-md border border-line bg-surface text-sm"
    >
      {LANGS.map((code) => {
        const active = code === lang
        return (
          <button
            key={code}
            type="button"
            lang={code}
            aria-label={t.language[code]}
            aria-pressed={active}
            onClick={() => setLang(code)}
            className={`min-w-10 px-3 py-1.5 font-medium not-first:border-s not-first:border-line ${
              active ? 'bg-accent-soft font-semibold text-primary' : 'text-fg-muted hover:bg-accent-soft hover:text-fg'
            }`}
          >
            {SHORT_LABEL[code]}
          </button>
        )
      })}
    </div>
  )
}
