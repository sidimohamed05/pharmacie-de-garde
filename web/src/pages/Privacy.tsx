import { ChevronLeft, ChevronRight } from 'lucide-react'
import { Link } from 'react-router'
import logoMark from '../assets/logo-mark.svg'
import { useI18n } from '../i18n/context'

/** The address the deletion requests go to (also written in the texts of privacy.sections). */
const PRIVACY_MAIL = 'dawai.mrapp@gmail.com'

/** « What we collect, why, who sees it, we do not sell it, how to ask for deletion » — public, no account needed (ar / fr / en). */
export function Privacy() {
  const { t, dir } = useI18n()
  const tp = t.privacy
  const Back = dir === 'rtl' ? ChevronRight : ChevronLeft
  const withMail = (text: string) =>
    text.split('{mail}').flatMap((part, i, all) =>
      i < all.length - 1
        ? [part, <a key={i} href={`mailto:${PRIVACY_MAIL}`} dir="ltr" className="font-semibold text-teal-dark underline">{PRIVACY_MAIL}</a>]
        : [part],
    )
  return (
    <div className="min-h-dvh bg-mist font-ui text-navy">
      <div className="mx-auto w-full max-w-[640px] px-4 pt-6 pb-12">
        <Link to="/" className="inline-flex h-11 items-center gap-1.5 rounded-control px-2 text-sm font-semibold text-teal-dark hover:bg-white focus-visible:outline-2 focus-visible:outline-teal">
          <Back size={16} aria-hidden="true" />
          {t.common.backHome}
        </Link>
        <header className="mt-2 flex items-center gap-3">
          <img src={logoMark} alt={t.appName} className="h-12 w-11" />
          <h1 className="font-display text-2xl leading-tight font-extrabold">{tp.title}</h1>
        </header>
        <p className="mt-4 text-[15px]">{tp.intro}</p>
        <p className="mt-1 text-xs text-slate">{tp.updated}</p>
        <div className="mt-5 flex flex-col gap-4">
          {tp.sections.map((s) => (
            <section key={s.h} className="rounded-card bg-white p-4">
              <h2 className="text-lg font-bold">{s.h}</h2>
              {s.p.length === 1 ? (
                <p className="mt-1 text-[15px]">{withMail(s.p[0])}</p>
              ) : (
                <ul className="mt-1 list-disc ps-5 text-[15px]">
                  {s.p.map((line) => (
                    <li key={line} className="mt-1">
                      {withMail(line)}
                    </li>
                  ))}
                </ul>
              )}
            </section>
          ))}
        </div>
      </div>
    </div>
  )
}
