import { BriefcaseMedical, ChevronLeft, ChevronRight } from 'lucide-react'
import { Link } from 'react-router'
import { useAuth } from '../auth/context'
import { useI18n } from '../i18n/context'
import { setMode } from '../lib/mode'

/** « I'm a pharmacist »: to /pro when already signed in, otherwise to the login page. */
export function PharmacistLink({ className = '' }: { className?: string }) {
  const { t, dir } = useI18n()
  const { session } = useAuth()
  const Chevron = dir === 'rtl' ? ChevronLeft : ChevronRight
  return (
    <Link
      to={session ? '/pro' : '/login'}
      onClick={() => session && setMode('pro')}
      className={`inline-flex min-h-11 items-center gap-2 rounded-control text-sm font-semibold text-teal-dark focus-visible:outline-2 focus-visible:outline-teal ${className}`}
    >
      <BriefcaseMedical size={18} aria-hidden="true" />
      {session ? t.home.myPharmacy : t.home.pharmacist}
      <Chevron size={16} aria-hidden="true" />
    </Link>
  )
}
