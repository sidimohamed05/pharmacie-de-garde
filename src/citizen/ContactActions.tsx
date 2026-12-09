import { MessageCircle, Navigation, Phone as PhoneIcon } from 'lucide-react'
import { useI18n } from '../i18n/context'
import { directionsUrl, telUrl, whatsappUrl, type Pharmacy } from './data'

const actionClass =
  'inline-flex h-10 flex-1 items-center justify-center gap-2 rounded-md border border-line bg-surface px-3 text-sm font-medium text-fg hover:border-accent hover:bg-accent-soft focus-visible:outline-2 focus-visible:outline-primary'

/** WhatsApp (ready-made message), call, directions. Missing data hides the button. */
export function ContactActions({ pharmacy, medicine }: { pharmacy: Pharmacy; medicine?: string | null }) {
  const { t } = useI18n()
  const message = medicine ? t.citizen.waMessageMedicine.replace('{medicine}', medicine) : t.citizen.waMessage
  const directions = directionsUrl(pharmacy)

  return (
    <div className="flex gap-2">
      {pharmacy.whatsapp && (
        <a className={actionClass} href={whatsappUrl(pharmacy.whatsapp, message)} target="_blank" rel="noopener noreferrer">
          <MessageCircle size={18} aria-hidden="true" className="text-primary" />
          {t.citizen.whatsapp}
        </a>
      )}
      {pharmacy.phone && (
        <a className={actionClass} href={telUrl(pharmacy.phone)}>
          <PhoneIcon size={18} aria-hidden="true" className="text-primary" />
          {t.citizen.call}
        </a>
      )}
      {directions && (
        <a className={actionClass} href={directions} target="_blank" rel="noopener noreferrer">
          <Navigation size={18} aria-hidden="true" className="text-primary" />
          {t.citizen.directions}
        </a>
      )}
    </div>
  )
}
