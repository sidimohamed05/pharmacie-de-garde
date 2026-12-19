import { Check } from 'lucide-react'
import { Link } from 'react-router'
import { BottomSheet } from '../../components/ui/BottomSheet'
import { LANGS, useI18n } from '../../i18n/context'

/** Language choice (and change of role), opened from the small button in the header. */
export function SettingsSheet({ open, onClose }: { open: boolean; onClose: () => void }) {
  const { t, lang, setLang } = useI18n()
  return (
    <BottomSheet open={open} onClose={onClose} title={t.home.settings}>
      <fieldset className="flex flex-col gap-2">
        <legend className="mb-2 text-sm font-semibold text-slate">{t.language.label}</legend>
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
      <Link to="/welcome" className="mt-4 flex min-h-11 items-center text-sm font-semibold text-teal-dark underline underline-offset-2">
        {t.nav.changeRole}
      </Link>
    </BottomSheet>
  )
}
