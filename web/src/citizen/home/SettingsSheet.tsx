import { Link } from 'react-router'
import { useAuth } from '../../auth/context'
import { PharmacistLink } from '../../components/PharmacistLink'
import { BottomSheet } from '../../components/ui/BottomSheet'
import { useI18n } from '../../i18n/context'
import { LanguageChoice } from '../LanguageChoice'

/**
 * Language choice, opened from the small button in the header. The way to the pharmacist side is
 * only shown to a pharmacist already signed in; the others find it at the bottom of « حسابي ».
 */
export function SettingsSheet({ open, onClose }: { open: boolean; onClose: () => void }) {
  const { t } = useI18n()
  const { session } = useAuth()
  return (
    <BottomSheet open={open} onClose={onClose} title={t.home.settings}>
      <LanguageChoice />
      {session && <PharmacistLink className="mt-4" />}
      <section className="mt-6 border-t border-edge pt-4" aria-labelledby="about-app">
        <h3 id="about-app" className="text-sm font-semibold text-navy">
          {t.guide.about}
        </h3>
        <p className="mt-1 text-sm text-slate">{t.guide.credits}</p>
        <Link to="/privacy" onClick={onClose} className="mt-2 inline-block text-sm font-semibold text-teal-dark underline">
          {t.privacy.link}
        </Link>
      </section>
    </BottomSheet>
  )
}
