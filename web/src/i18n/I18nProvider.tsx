import { useCallback, useLayoutEffect, useMemo, useState, type ReactNode } from 'react'
import { readStorage, writeStorage } from '../lib/storage'
import ar from './ar'
import en from './en'
import fr from './fr'
import { DEFAULT_LANG, I18nContext, LANG_STORAGE_KEY, dirOf, isLang, type Lang } from './context'

const MESSAGES = { ar, fr, en }

function initialLang(): Lang {
  const saved = readStorage(LANG_STORAGE_KEY)
  return isLang(saved) ? saved : DEFAULT_LANG
}

export function I18nProvider({ children }: { children: ReactNode }) {
  const [lang, setLangState] = useState<Lang>(initialLang)
  const dir = dirOf(lang)

  // Keep <html lang dir> in sync before paint to avoid a flash of wrong direction.
  useLayoutEffect(() => {
    document.documentElement.lang = lang
    document.documentElement.dir = dir
  }, [lang, dir])

  const setLang = useCallback((next: Lang) => {
    setLangState(next)
    writeStorage(LANG_STORAGE_KEY, next)
  }, [])

  const value = useMemo(() => ({ lang, dir, t: MESSAGES[lang], setLang }), [lang, dir, setLang])

  return <I18nContext.Provider value={value}>{children}</I18nContext.Provider>
}
