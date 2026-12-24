import { ChevronDown, LayoutGrid } from 'lucide-react'
import { Link, useNavigate } from 'react-router'
import { useI18n } from '../i18n/context'
import { useMembership, type Membership } from './membership'

/** Role of a membership in words (owner / worker / viewer). */
export function useRoleLabel() {
  const { t } = useI18n()
  return (role: Membership['role']) => (role === 'owner' ? t.multi.roleOwner : role === 'co_owner' ? t.multi.roleCoOwner : role === 'viewer' ? t.multi.roleViewer : t.multi.roleWorker)
}

/**
 * Pharmacy chooser at the top: name + role. Shown only when the account has more than one active
 * pharmacy. The choice is kept on this device. Also the way to the side-by-side summary.
 */
export function PharmacySwitcher({ dark = false, className = '' }: { dark?: boolean; className?: string }) {
  const { t } = useI18n()
  const { membership, memberships, setActive } = useMembership()
  const navigate = useNavigate()
  const roleLabel = useRoleLabel()
  const active = memberships.filter((m) => m.status === 'active')
  if (active.length < 2 || !membership) return null
  return (
    <div className={`flex flex-col gap-2 ${className}`}>
      <label className={`text-xs font-semibold ${dark ? 'text-on-navy-muted' : 'text-slate'}`} htmlFor="pharmacy-switcher">
        {t.multi.switcher}
      </label>
      {/* Solid white field + navy text (about 14:1, WCAG AA) in both states; appearance-none so the browser cannot restyle it. */}
      <div className="relative">
        <select
          id="pharmacy-switcher"
          value={membership.pharmacy_id}
          onChange={(e) => {
            setActive(e.target.value)
            if (membership.role !== 'viewer') void navigate('/pro')
          }}
          className={`h-11 w-full appearance-none rounded-control border bg-white ps-3 pe-9 text-sm font-bold text-navy opacity-100 ${dark ? 'border-white' : 'border-navy/40'}`}
          style={{ colorScheme: 'light', color: '#0b2e59', backgroundColor: '#ffffff' }}
        >
          {active.map((m) => (
            <option key={m.pharmacy_id} value={m.pharmacy_id} className="bg-white text-navy">
              {m.pharmacy.name} — {roleLabel(m.role)}
            </option>
          ))}
        </select>
        <ChevronDown size={18} aria-hidden="true" className="pointer-events-none absolute end-3 top-1/2 -translate-y-1/2 text-navy" />
      </div>
      <Link to={membership.role === 'viewer' ? '/pro' : '/pro/overview'} className={`inline-flex items-center gap-2 text-sm font-semibold ${dark ? 'text-lime' : 'text-teal-dark'}`}>
        <LayoutGrid size={16} aria-hidden="true" />
        {t.multi.overview}
      </Link>
    </div>
  )
}
