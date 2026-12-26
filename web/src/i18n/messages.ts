import ar, { type Messages } from './ar'
import { DEFAULT_LANG, LANG_STORAGE_KEY, isLang, type Lang } from './context'
import { readStorage } from '../lib/storage'

/*
 * Arabic (the default) is in the first download. French and English are each their own file, fetched when
 * chosen; the service worker keeps them, so they also open without a connection.
 */
const loaded: Partial<Record<Lang, Messages>> = { ar }
const loaders: Record<Exclude<Lang, 'ar'>, () => Promise<{ default: Messages }>> = {
  fr: () => import('./fr'),
  en: () => import('./en'),
}

export async function loadMessages(lang: Lang): Promise<Messages> {
  return (loaded[lang] ??= (await loaders[lang as Exclude<Lang, 'ar'>]()).default)
}

/** Already here, or null. */
export const messagesOf = (lang: Lang): Messages | null => loaded[lang] ?? null

export function savedLang(): Lang {
  const saved = readStorage(LANG_STORAGE_KEY)
  return isLang(saved) ? saved : DEFAULT_LANG
}
