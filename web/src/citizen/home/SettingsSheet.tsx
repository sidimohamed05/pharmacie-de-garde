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
    </BottomSheet>
  )
}
