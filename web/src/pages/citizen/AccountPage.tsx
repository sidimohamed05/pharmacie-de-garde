import { BriefcaseMedical, CalendarCheck, ChevronLeft, ChevronRight, Languages } from 'lucide-react'
import { useEffect, useState } from 'react'
import { Link } from 'react-router'
import { useAuth } from '../../auth/context'
import { InstallCard } from '../../citizen/InstallCard'
import { LanguageChoice } from '../../citizen/LanguageChoice'
import { DeleteAccount } from '../../components/DeleteAccount'
import { PharmacistLink } from '../../components/PharmacistLink'
import { Card } from '../../components/ui/Card'
import { IconButton } from '../../components/ui/IconButton'
import { getAuthSession } from '../../data'
import { useBack } from '../../hooks/useBack'
import { useI18n } from '../../i18n/context'

/** /account — « حسابي » of the citizen: language, reservations; the pharmacist door is at the bottom. */
export function AccountPage() {
  const { t, dir } = useI18n()
  const { session } = useAuth()
  const BackIcon = dir === 'rtl' ? ChevronRight : ChevronLeft
  const goBack = useBack('/')
  const Chevron = dir === 'rtl' ? ChevronLeft : ChevronRight
  // A citizen has no account to sign in to, but booking creates an anonymous one: that one can be deleted here.
  const [anonymous, setAnonymous] = useState(false)
  useEffect(() => {
    let active = true
    getAuthSession()
      .then((s) => active && setAnonymous(Boolean(s?.user.is_anonymous)))
      .catch(() => undefined)
    return () => {
      active = false
    }
  }, [])

  return (
    <div className="min-h-dvh bg-mist font-ui text-navy">
      <main className="mx-auto flex w-full max-w-[480px] flex-col gap-4 px-4 pb-12 md:pt-6">
        <header className="flex items-center gap-3 pt-4.5">
          <IconButton variant="surface" icon={BackIcon} label={t.common.back} onClick={goBack} />
          <h1 className="font-display text-xl font-extrabold">{t.account.title}</h1>
        </header>

        {session && (
          <Link
            to="/pro"
            className="flex min-h-14 items-center gap-3 rounded-card bg-navy p-4 font-semibold text-white focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-teal"
          >
            <BriefcaseMedical size={22} className="text-lime" aria-hidden="true" />
            <span className="flex-1">{t.home.myPharmacy}</span>
            <Chevron size={18} aria-hidden="true" />
          </Link>
        )}

        <InstallCard />

        <Card className="flex flex-col gap-1 p-2">
          <Link
            to="/r"
            className="flex min-h-12 items-center gap-3 rounded-control px-3 font-semibold hover:bg-mist focus-visible:outline-2 focus-visible:outline-teal"
          >
            <CalendarCheck size={20} className="text-teal-dark" aria-hidden="true" />
            <span className="flex-1">{t.home.navBookings}</span>
            <Chevron size={18} className="text-slate" aria-hidden="true" />
          </Link>
        </Card>

        <Card className="flex flex-col gap-2">
          <h2 className="inline-flex items-center gap-2 font-display text-lg font-extrabold">
            <Languages size={20} className="text-teal-dark" aria-hidden="true" />
            {t.account.language}
          </h2>
          <LanguageChoice hideLegend />
        </Card>

        {anonymous && (
          <Card className="flex flex-col p-2">
            <DeleteAccount citizen />
          </Card>
        )}

        {!session && (
          <p className="flex justify-center pt-4">
            <PharmacistLink />
          </p>
        )}
      </main>
    </div>
  )
}
