import { Check } from 'lucide-react'
import { LANGS, useI18n } from '../i18n/context'

/** The three languages as big buttons (settings sheet of the home, « حسابي »). */
export function LanguageChoice({ hideLegend = false }: { hideLegend?: boolean }) {
  const { t, lang, setLang } = useI18n()
  return (
    <fieldset className="flex flex-col gap-2">
      <legend className={hideLegend ? 'sr-only' : 'mb-2 text-sm font-semibold text-slate'}>{t.language.label}</legend>
      {LANGS.map((code) => {
        const active = code === lang
        return (
          <button
            key={code}
            type="button"
            lang={code}
            aria-pressed={active}
            onClick={() => setLang(code)}
            className={`flex min-h-12 items-center justify-between rounded-control px-4 text-start font-semibold focus-visible:outline-2 focus-visible:outline-teal ${active ? 'bg-navy text-white' : 'bg-mist text-navy hover:bg-edge'}`}
          >
            {t.language[code]}
            {active && <Check size={18} strokeWidth={2.6} className="text-lime" aria-hidden="true" />}
          </button>
        )
      })}
    </fieldset>
  )
}
