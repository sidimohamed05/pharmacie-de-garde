import type { SalePaymentMethod } from '../../data'
import type { Lang } from '../../i18n/context'

/** The method's name in the current language (the list comes from the database: it can grow). */
export const methodName = (m: SalePaymentMethod, lang: Lang): string => (lang === 'ar' ? m.name_ar : lang === 'fr' ? m.name_fr : m.name_en)
