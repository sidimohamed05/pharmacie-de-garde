import type { ReactNode } from 'react'
import { ChevronLeft, ChevronRight } from 'lucide-react'
import { Link } from 'react-router'
import logoMark from '../../assets/logo-mark.svg'
import { LANGS, useI18n, type Lang } from '../../i18n/context'
import { setRole } from '../../lib/role'

const SHORT_LABEL: Record<Lang, string> = { ar: 'ع', fr: 'FR', en: 'EN' }

/** ع · FR · EN on the navy header. */
function HeaderLanguages() {
  const { lang, t, setLang } = useI18n()
  return (
    <div role="group" aria-label={t.language.label} className="flex h-11 items-center rounded-[12px] bg-white/10 px-1">
      {LANGS.map((code) => (
        <button
          key={code}
          type="button"
          lang={code}
          aria-label={t.language[code]}
          aria-pressed={code === lang}
          onClick={() => setLang(code)}
          className={`h-9 min-w-9 rounded-[9px] px-2 text-[13px] font-semibold focus-visible:outline-2 focus-visible:outline-lime ${
            code === lang ? 'bg-white text-navy' : 'text-white hover:bg-white/10'
          }`}
        >
          {SHORT_LABEL[code]}
        </button>
      ))}
    </div>
  )
}

/**
 * Pharmacist sign-in pages (design/mockups/ProLogin.dc.html): navy header with the logo and
 * a big title, the form in a white card floating over it, links under the card.
 * `title` is the page's h1; `accent` adds a lime second line.
 */
export function AuthCard({ title, accent, children, footer }: { title: string; accent?: string; children: ReactNode; footer?: ReactNode }) {
  const { t, dir } = useI18n()
  const Back = dir === 'rtl' ? ChevronRight : ChevronLeft
  return (
    <div className="pro-v2 min-h-dvh bg-mist font-ui text-navy">
      <div className="mx-auto w-full max-w-[480px] pb-10 md:pt-8">
        <header className="relative overflow-hidden bg-navy px-6 pt-7 pb-30 text-white md:rounded-hero">
          <span aria-hidden="true" className="absolute -top-35 -left-27.5 size-75 rounded-full bg-teal opacity-30" />
          <span aria-hidden="true" className="absolute -right-12.5 -bottom-10 size-40 rounded-full bg-leaf opacity-20" />
          <div className="relative flex items-center justify-between gap-3">
            <Link
              to="/citizen"
              onClick={() => setRole('citizen')}
              className="inline-flex h-11 items-center gap-1.5 rounded-[12px] border border-white/20 px-3 text-[13px] font-semibold text-white hover:bg-white/10 focus-visible:outline-2 focus-visible:outline-lime"
            >
              <Back size={16} strokeWidth={2.2} aria-hidden="true" />
              {t.proAuth.imCitizen}
            </Link>
            <HeaderLanguages />
          </div>
          <div className="relative mt-7 flex size-17 items-center justify-center rounded-[22px] bg-white">
            <img src={logoMark} alt={t.appName} className="h-13.5 w-12" />
          </div>
          <p className="relative mt-4 inline-flex rounded-full bg-lime px-3 py-1 text-xs font-bold text-navy">{t.proAuth.space}</p>
          <h1 className="relative mt-3 font-display text-[28px] leading-tight font-extrabold">
            {title}
            {accent && (
              <>
                <br />
                <span className="text-lime">{accent}</span>
              </>
            )}
          </h1>
        </header>

        <section className="relative z-10 mx-4 -mt-23 flex flex-col gap-4 rounded-[28px] bg-white px-5 py-5.5 shadow-float">{children}</section>

        {footer && <div className="mt-6 flex flex-col items-center gap-2 px-6 text-center text-sm text-slate">{footer}</div>}
      </div>
    </div>
  )
}

/** Kept for the pages that still pass their links as children: rendered under the form, in the card. */
export function AuthLinks({ children }: { children: ReactNode }) {
  return <div className="flex flex-col gap-2 border-t border-edge pt-4 text-sm">{children}</div>
}
