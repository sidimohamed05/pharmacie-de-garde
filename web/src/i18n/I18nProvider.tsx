import { useCallback, useLayoutEffect, useMemo, useRef, useState, type ReactNode } from 'react'
import { writeStorage } from '../lib/storage'
import ar from './ar'
import { I18nContext, LANG_STORAGE_KEY, dirOf, type Lang } from './context'
import { loadMessages, messagesOf, savedLang } from './messages'

/** The saved language, if its texts are here (main.tsx loads them before the first screen); else Arabic. */
function initialLang(): Lang {
  const saved = savedLang()
  return messagesOf(saved) ? saved : 'ar'
}

export function I18nProvider({ children }: { children: ReactNode }) {
  const [lang, setLangState] = useState<Lang>(initialLang)
  const dir = dirOf(lang)

  // Keep <html lang dir> in sync before paint to avoid a flash of wrong direction.
  useLayoutEffect(() => {
    document.documentElement.lang = lang
    document.documentElement.dir = dir
  }, [lang, dir])

  // The last choice wins, whichever file arrives first.
  const wanted = useRef(lang)
  const setLang = useCallback((next: Lang) => {
    wanted.current = next
    writeStorage(LANG_STORAGE_KEY, next)
    loadMessages(next).then(
      () => wanted.current === next && setLangState(next),
      (error: unknown) => console.warn('[i18n]', error), // no connection and not saved yet: stays as it is
    )
  }, [])

  const value = useMemo(() => ({ lang, dir, t: messagesOf(lang) ?? ar, setLang }), [lang, dir, setLang])

  return <I18nContext.Provider value={value}>{children}</I18nContext.Provider>
}
