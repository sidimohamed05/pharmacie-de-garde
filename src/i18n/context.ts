import { createContext, useContext } from 'react'
import type { Messages } from './ar'

export const LANGS = ['ar', 'fr', 'en'] as const
export type Lang = (typeof LANGS)[number]

export const DEFAULT_LANG: Lang = 'ar'
export const LANG_STORAGE_KEY = 'dawai.lang'

export function dirOf(lang: Lang): 'rtl' | 'ltr' {
  return lang === 'ar' ? 'rtl' : 'ltr'
}

// Locale used by Intl.NumberFormat. Arabic deliberately uses French separators with
// Western digits (1 340 · 1 018,50), the form Mauritanian readers expect.
const LOCALES: Record<Lang, string> = { ar: 'fr-MR', fr: 'fr-MR', en: 'en' }

export function localeOf(lang: Lang): string {
  return LOCALES[lang]
}

export function isLang(value: unknown): value is Lang {
  return typeof value === 'string' && (LANGS as readonly string[]).includes(value)
}

export type I18nValue = {
  lang: Lang
  dir: 'rtl' | 'ltr'
  t: Messages
  setLang: (lang: Lang) => void
}

export const I18nContext = createContext<I18nValue | null>(null)

export function useI18n(): I18nValue {
  const value = useContext(I18nContext)
  if (!value) throw new Error('useI18n must be used inside <I18nProvider>')
  return value
}
