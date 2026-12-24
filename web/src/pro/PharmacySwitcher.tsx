import { LayoutGrid } from 'lucide-react'
import { Link, useNavigate } from 'react-router'
import { useI18n } from '../i18n/context'
import { useMembership, type Membership } from './membership'

/** Role of a membership in words (owner / worker / viewer). */
export function useRoleLabel() {
  const { t } = useI18n()
  return (role: Membership['role']) => (role === 'owner' ? t.multi.roleOwner : role === 'viewer' ? t.multi.roleViewer : t.multi.roleWorker)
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
      <select
        id="pharmacy-switcher"
        value={membership.pharmacy_id}
        onChange={(e) => {
          setActive(e.target.value)
          void navigate('/pro')
        }}
        className={`h-11 w-full rounded-control border px-3 text-sm font-semibold ${dark ? 'border-white/20 bg-navy-deep text-white' : 'border-edge bg-white text-navy'}`}
        style={{ colorScheme: dark ? 'dark' : 'light' }}
      >
        {active.map((m) => (
          <option key={m.pharmacy_id} value={m.pharmacy_id} className={dark ? 'bg-navy-deep text-white' : 'bg-white text-navy'}>
            {m.pharmacy.name} — {roleLabel(m.role)}
          </option>
        ))}
      </select>
      <Link to="/pro/overview" className={`inline-flex items-center gap-2 text-sm font-semibold ${dark ? 'text-lime' : 'text-teal-dark'}`}>
        <LayoutGrid size={16} aria-hidden="true" />
        {t.multi.overview}
      </Link>
    </div>
  )
}
