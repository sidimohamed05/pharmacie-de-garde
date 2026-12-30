import { useLocation } from 'react-router'
import { isManagerRole } from '../data'
import { useI18n } from '../i18n/context'
import { useMembership } from './membership'
import { SectionTabs } from './SectionTabs'
import { useRequests } from './shell'

/*
 * The sections that gather several pages under one entry of the navigation. The pages keep their own
 * addresses (notification links, the server's guards): only the tabs tie them together. A tab is shown
 * only to the roles that may open its page.
 */

/**
 * « Team and attendance »: my clock-in (owner, co-owner), the attendance log and the team (also a viewer,
 * read only). A worker has the clock-in alone, so no tabs.
 */
export function TeamTabs() {
  const { t } = useI18n()
  const { pathname } = useLocation()
  const { membership } = useMembership()
  if (membership?.status !== 'active' || membership.role === 'worker') return null
  const tab = (to: string, label: string) => ({ to, label, active: pathname.startsWith(to) })
  return (
    <SectionTabs
      label={t.proNav.teamHub}
      tabs={[
        ...(isManagerRole(membership.role) ? [tab('/pro/clock', t.proNav.myClock)] : []),
        tab('/pro/attendance', t.proNav.attendance),
        tab('/pro/team', t.proNav.team),
      ]}
    />
  )
}

/** « Stock »: the stock and the purchases (the suppliers' directory belongs to the purchases). Every role. */
export function StockTabs() {
  const { t } = useI18n()
  const { pathname } = useLocation()
  const purchases = pathname.startsWith('/pro/purchases') || pathname.startsWith('/pro/suppliers')
  return (
    <SectionTabs
      label={t.proNav.stock}
      tabs={[
        { to: '/pro/stock', label: t.proNav.stock, active: !purchases },
        { to: '/pro/purchases', label: t.proNav.purchases, active: purchases },
      ]}
    />
  )
}

/** « Sell »: the till screen and the citizens' requests. Not for a viewer (inside the pharmacist shell). */
export function SellTabs() {
  const { t } = useI18n()
  const { pathname } = useLocation()
  const { pendingCount } = useRequests()
  return (
    <SectionTabs
      label={t.proNav.sell}
      tabs={[
        { to: '/pro/sell', label: t.proNav.sellTab, active: pathname.startsWith('/pro/sell') },
        { to: '/pro/requests', label: t.proNav.requests, active: pathname.startsWith('/pro/requests'), badge: pendingCount },
      ]}
    />
  )
}
