import { ChevronLeft, ChevronRight } from 'lucide-react'
import { useEffect, useState } from 'react'
import { Link } from 'react-router'
import logoMark from '../assets/logo-mark.svg'
import { DeleteAccount } from '../components/DeleteAccount'
import { getAuthSession } from '../data'
import { useI18n } from '../i18n/context'

const MAIL = 'dawai.mrapp@gmail.com'

/** /delete-account — public (the stores ask for it): how to delete an account, and the button when signed in here. */
export function DeleteAccountPage() {
  const { t, dir } = useI18n()
  const tp = t.deleteAccount.page
  const Back = dir === 'rtl' ? ChevronRight : ChevronLeft
  /** null: not signed in on this device; true: an anonymous citizen. */
  const [citizen, setCitizen] = useState<boolean | null>(null)

  useEffect(() => {
    let active = true
    getAuthSession()
      .then((s) => active && setCitizen(s ? Boolean(s.user.is_anonymous) : null))
      .catch(() => undefined)
    return () => {
      active = false
    }
  }, [])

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
        <div className="mt-5 flex flex-col gap-4">
          {tp.sections.map((s) => (
            <section key={s.h} className="rounded-card bg-white p-4">
              <h2 className="text-lg font-bold">{s.h}</h2>
              <ul className="mt-1 list-disc ps-5 text-[15px]">
                {s.p.map((line) => (
                  <li key={line} className="mt-1">
                    {line}
                  </li>
                ))}
              </ul>
            </section>
          ))}
          <section className="rounded-card bg-white p-4">
            <h2 className="text-lg font-bold">{tp.mailTitle}</h2>
            <p className="mt-1 text-[15px]">{tp.mailText}</p>
            <a href={`mailto:${MAIL}`} dir="ltr" className="inline-flex min-h-11 items-center font-semibold text-teal-dark underline">
              {MAIL}
            </a>
          </section>
          {citizen !== null && (
            <section className="flex flex-col rounded-card bg-white p-3">
              <DeleteAccount citizen={citizen} />
            </section>
          )}
        </div>
      </div>
    </div>
  )
}
