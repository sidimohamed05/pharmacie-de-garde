// Texts of the notifications, in the language of each device (ar by default). The database only queues
// a kind and its values (032); everything the person reads is written here.

export type Kind = 'reservation_new' | 'reservation_accepted' | 'reservation_rejected' | 'subscription_ending' | 'expiry_soon'
export type Lang = 'ar' | 'fr' | 'en'
export type Args = Record<string, unknown>
export type Message = { title: string; body: string; url: string; channel: 'dawai_bookings' | 'dawai_general' }

const TEXTS: Record<Lang, Record<Kind, { title: string; body: string }>> = {
  ar: {
    reservation_new: { title: 'حجز جديد', body: '{medicine} × {quantity} — الرمز {code}' },
    reservation_accepted: { title: 'تم قبول حجزك', body: '{pharmacy} جهّزت {medicine}. احضر قبل الساعة {time} بالرمز {code}.' },
    reservation_rejected: { title: 'تعذّر حجزك', body: '{pharmacy}: {reason}' },
    subscription_ending: { title: 'ينتهي اشتراكك بعد 3 أيام', body: 'جدّد اشتراك {pharmacy} حتى يبقى مخزونك ظاهراً للمواطنين.' },
    expiry_soon: { title: '{count} أدوية تنتهي صلاحيتها خلال 3 أشهر', body: '{pharmacy}: افتح «قاربت الانتهاء» لترى الدفعات وتبيع الأقرب انتهاءً أولاً.' },
  },
  fr: {
    reservation_new: { title: 'Nouvelle réservation', body: '{medicine} × {quantity} — code {code}' },
    reservation_accepted: { title: 'Réservation acceptée', body: '{pharmacy} a préparé {medicine}. Passez avant {time} avec le code {code}.' },
    reservation_rejected: { title: 'Réservation refusée', body: '{pharmacy} : {reason}' },
    subscription_ending: { title: 'Votre abonnement finit dans 3 jours', body: 'Renouvelez l’abonnement de {pharmacy} pour que votre stock reste visible.' },
    expiry_soon: { title: '{count} médicaments expirent dans 3 mois', body: '{pharmacy} : ouvrez « Bientôt périmés » pour voir les lots et vendre d’abord les plus proches.' },
  },
  en: {
    reservation_new: { title: 'New reservation', body: '{medicine} × {quantity} — code {code}' },
    reservation_accepted: { title: 'Reservation accepted', body: '{pharmacy} prepared {medicine}. Come before {time} with code {code}.' },
    reservation_rejected: { title: 'Reservation refused', body: '{pharmacy}: {reason}' },
    subscription_ending: { title: 'Your subscription ends in 3 days', body: 'Renew the subscription of {pharmacy} so your stock stays visible.' },
    expiry_soon: { title: '{count} medicines expire within 3 months', body: '{pharmacy}: open “Expiring soon” to see the batches and sell the nearest first.' },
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
  if (kind === 'expiry_soon') return '/pro/expiry'
  return id ? `/r/${id}` : '/r'
}

/**
 * « N medicines expire within 3 months », with the grammar of each language (Arabic: 1, 2, 3–10, 11+).
 * Nothing soon but some already expired: another sentence.
 */
function expiryTexts(lang: Lang, args: Args): { title: string; body: string } {
  const soon = Math.max(0, Math.trunc(Number(args.count) || 0))
  const expired = Math.max(0, Math.trunc(Number(args.expired) || 0))
  const base = TEXTS[lang].expiry_soon
  if (soon === 0 && expired > 0) {
    const title = {
      ar: '{expired} من الأدوية منتهية الصلاحية في مخزونك',
      fr: '{expired} médicament(s) périmé(s) dans votre stock',
      en: '{expired} expired medicine(s) in your stock',
    }[lang]
    return { title, body: base.body }
  }
  if (lang === 'ar') {
    const title =
      soon === 1 ? 'دواء واحد تنتهي صلاحيته خلال 3 أشهر' : soon === 2 ? 'دواءان تنتهي صلاحيتهما خلال 3 أشهر' : soon <= 10 ? base.title : '{count} دواءً تنتهي صلاحيتها خلال 3 أشهر'
    return { title, body: base.body }
  }
  if (soon === 1) {
    return { title: lang === 'fr' ? '1 médicament expire dans 3 mois' : '1 medicine expires within 3 months', body: base.body }
  }
  return base
}

export function buildMessage(kind: Kind, lang: string, args: Args): Message {
  const language = (['ar', 'fr', 'en'] as const).find((l) => l === lang) ?? 'ar'
  const texts = kind === 'expiry_soon' ? expiryTexts(language, args) : TEXTS[language][kind]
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
