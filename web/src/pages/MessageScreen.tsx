import type { ReactNode } from 'react'
import logoMark from '../assets/logo-mark.svg'
import { useI18n } from '../i18n/context'

/** Full-page message (404, crash, configuration): navy page, logo, big title, white card. */
export function MessageScreen({ code, title, text, children }: { code?: ReactNode; title: string; text: string; children?: ReactNode }) {
  const { t } = useI18n()
  return (
    <main className="relative flex min-h-dvh flex-col items-center justify-center gap-6 overflow-hidden bg-navy px-5 py-10 font-ui text-white">
      <span aria-hidden="true" className="absolute -top-30 -left-20 size-75 rounded-full bg-teal opacity-30" />
      <span aria-hidden="true" className="absolute -right-12 -bottom-12 size-50 rounded-full bg-leaf opacity-20" />
      <div className="relative flex size-17 items-center justify-center rounded-[22px] bg-white">
        <img src={logoMark} alt={t.appName} className="h-13.5 w-12" />
      </div>
      <div className="relative flex max-w-md flex-col items-center gap-2 text-center">
        {code && <p className="font-display text-[72px] leading-none font-extrabold text-lime">{code}</p>}
        <h1 className="font-display text-[26px] leading-tight font-extrabold">{title}</h1>
        <p className="text-[15px] text-on-navy">{text}</p>
      </div>
      {children && <div className="relative flex w-full max-w-sm flex-col gap-2.5">{children}</div>}
    </main>
  )
}

/** Same look as a large Button, for links to the home page. */
export const homeLinkClass =
  'inline-flex h-14 w-full items-center justify-center gap-2 rounded-button bg-lime px-5 font-display text-[17px] font-extrabold text-navy hover:brightness-95 focus-visible:outline-3 focus-visible:outline-offset-2 focus-visible:outline-white'
