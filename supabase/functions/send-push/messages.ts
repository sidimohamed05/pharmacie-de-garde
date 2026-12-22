// Texts of the notifications, in the language of each device (ar by default). The database only queues
// a kind and its values (032); everything the person reads is written here.

export type Kind = 'reservation_new' | 'reservation_accepted' | 'reservation_rejected' | 'subscription_ending'
export type Lang = 'ar' | 'fr' | 'en'
export type Args = Record<string, unknown>
export type Message = { title: string; body: string; url: string; channel: 'dawai_bookings' | 'dawai_general' }

const TEXTS: Record<Lang, Record<Kind, { title: string; body: string }>> = {
  ar: {
    reservation_new: { title: 'حجز جديد', body: '{medicine} × {quantity} — الرمز {code}' },
    reservation_accepted: { title: 'تم قبول حجزك', body: '{pharmacy} جهّزت {medicine}. احضر قبل الساعة {time} بالرمز {code}.' },
    reservation_rejected: { title: 'تعذّر حجزك', body: '{pharmacy}: {reason}' },
    subscription_ending: { title: 'ينتهي اشتراكك بعد 3 أيام', body: 'جدّد اشتراك {pharmacy} حتى يبقى مخزونك ظاهراً للمواطنين.' },
  },
  fr: {
    reservation_new: { title: 'Nouvelle réservation', body: '{medicine} × {quantity} — code {code}' },
    reservation_accepted: { title: 'Réservation acceptée', body: '{pharmacy} a préparé {medicine}. Passez avant {time} avec le code {code}.' },
    reservation_rejected: { title: 'Réservation refusée', body: '{pharmacy} : {reason}' },
    subscription_ending: { title: 'Votre abonnement finit dans 3 jours', body: 'Renouvelez l’abonnement de {pharmacy} pour que votre stock reste visible.' },
  },
  en: {
    reservation_new: { title: 'New reservation', body: '{medicine} × {quantity} — code {code}' },
    reservation_accepted: { title: 'Reservation accepted', body: '{pharmacy} prepared {medicine}. Come before {time} with code {code}.' },
    reservation_rejected: { title: 'Reservation refused', body: '{pharmacy}: {reason}' },
    subscription_ending: { title: 'Your subscription ends in 3 days', body: 'Renew the subscription of {pharmacy} so your stock stays visible.' },
  },
}

export const KINDS = Object.keys(TEXTS.ar) as Kind[]

/** Each value is isolated (FSI … PDI): a Latin medicine name inside an Arabic sentence keeps its order. */
const isolate = (value: string) => `\u2068${value}\u2069`

/** Time of day in Nouakchott (UTC), 24 h: 14:05. */
function timeOfDay(iso: unknown): string {
  const date = typeof iso === 'string' ? new Date(iso) : null
  if (!date || Number.isNaN(date.getTime())) return '—'
  return `${String(date.getUTCHours()).padStart(2, '0')}:${String(date.getUTCMinutes()).padStart(2, '0')}`
}

function urlOf(kind: Kind, args: Args): string {
  const id = typeof args.reservation_id === 'string' && /^[0-9a-f-]{36}$/.test(args.reservation_id) ? args.reservation_id : null
  if (kind === 'reservation_new') return '/pro/requests'
  if (kind === 'subscription_ending') return '/pro/subscription'
  return id ? `/r/${id}` : '/r'
}

export function buildMessage(kind: Kind, lang: string, args: Args): Message {
  const texts = TEXTS[(['ar', 'fr', 'en'] as const).find((l) => l === lang) ?? 'ar'][kind]
  const values: Record<string, string> = { time: timeOfDay(args.expires_at) }
  for (const [key, value] of Object.entries(args)) {
    if (typeof value === 'string' || typeof value === 'number') values[key] = String(value).slice(0, 120)
  }
  const fill = (text: string) => text.replace(/\{(\w+)\}/g, (_, key: string) => isolate(values[key] ?? '—'))
  return {
    title: fill(texts.title),
    body: fill(texts.body),
    url: urlOf(kind, args),
    channel: kind === 'reservation_new' ? 'dawai_bookings' : 'dawai_general',
  }
}
