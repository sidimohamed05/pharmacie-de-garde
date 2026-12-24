import { BriefcaseMedical, ChevronLeft, ChevronRight, Eye } from 'lucide-react'
import { Link } from 'react-router'
import { useAuth } from '../auth/context'
import { useAccountKind } from '../auth/useAccountKind'
import { useI18n } from '../i18n/context'
import { setMode } from '../lib/mode'

/**
 * The way into the work side (044). Signed out: two clear buttons, « I'm a pharmacist » and « I'm a
 * viewer » (the account kind is chosen at sign-up and never changes). Signed in: one link to the
 * person's own space, named after their kind.
 */
export function PharmacistLink({ className = '' }: { className?: string }) {
  const { t, dir } = useI18n()
  const { session } = useAuth()
  const { kind } = useAccountKind()
  const Chevron = dir === 'rtl' ? ChevronLeft : ChevronRight
  const link = 'inline-flex min-h-11 items-center gap-2 rounded-control text-sm font-semibold text-teal-dark focus-visible:outline-2 focus-visible:outline-teal'
  if (session) {
    return (
      <Link to="/pro" onClick={() => setMode('pro')} className={`${link} ${className}`}>
        {kind === 'viewer' ? <Eye size={18} aria-hidden="true" /> : <BriefcaseMedical size={18} aria-hidden="true" />}
        {kind === 'viewer' ? t.viewer.start.myDashboard : t.home.myPharmacy}
        <Chevron size={16} aria-hidden="true" />
      </Link>
    )
  }
  const button = 'inline-flex min-h-11 flex-1 items-center justify-center gap-2 rounded-control border border-edge bg-white px-3 text-sm font-bold text-navy focus-visible:outline-2 focus-visible:outline-teal'
  return (
    <div className={`flex gap-2 ${className}`}>
      <Link to="/login" className={button}>
        <BriefcaseMedical size={18} aria-hidden="true" />
        {t.viewer.start.pharmacist}
      </Link>
      <Link to="/login?as=viewer" className={button}>
        <Eye size={18} aria-hidden="true" />
        {t.viewer.start.viewer}
      </Link>
    </div>
  )
}
