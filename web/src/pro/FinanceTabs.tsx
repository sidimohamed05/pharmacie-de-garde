import { Link, useLocation, useSearchParams } from 'react-router'
import { isManagerRole } from '../data'
import { useI18n } from '../i18n/context'
import { useMembership } from './membership'
import { useMayCredit } from './parties/useMayCredit'

/*
 * The tabs of « Finance »: sales log, till, debts. Owner, co-owner and viewer: debts are those of suppliers and
 * customers (/pro/money). A worker: log and till (the server gives him only his own), and « debts » only when he may
 * sell on credit, leading to the customers alone, never to anything about suppliers.
 */
export function FinanceTabs() {
  const { t } = useI18n()
  const { pathname } = useLocation()
  const [params] = useSearchParams()
  const { membership } = useMembership()
  const worker = membership?.role === 'worker'
  const credit = useMayCredit(membership?.pharmacy_id ?? '', worker)
  if (!membership) return null

  // The log and the till show the same period: it goes along from one to the other.
  const period = new URLSearchParams()
  for (const key of ['p', 'from', 'to']) {
    const value = params.get(key)
    if (value) period.set(key, value)
  }
  const query = period.size ? `?${period}` : ''
  const all = isManagerRole(membership.role) || membership.role === 'viewer'

  const tabs = [
    { to: '/pro/transactions', label: t.proNav.transactions, active: pathname.startsWith('/pro/transactions'), search: query },
    { to: '/pro/cash', label: t.proNav.till, active: pathname.startsWith('/pro/cash'), search: query },
    ...(all || credit
      ? [{ to: all ? '/pro/money' : '/pro/customers', label: t.proNav.debts, active: /^\/pro\/(money|customers)/.test(pathname), search: '' }]
      : []),
  ]
  return (
    <nav aria-label={t.proNav.finance} className="flex gap-1 rounded-card border border-edge bg-white p-1 print:hidden">
      {tabs.map((tab) => (
        <Link
          key={tab.to}
          to={`${tab.to}${tab.search}`}
          replace
          aria-current={tab.active ? 'page' : undefined}
          className={`flex min-h-11 flex-1 items-center justify-center rounded-control px-2 text-center text-sm font-bold focus-visible:outline-2 focus-visible:outline-teal ${
            tab.active ? 'bg-navy text-white' : 'hover:bg-mist'
          }`}
        >
          {tab.label}
        </Link>
      ))}
    </nav>
  )
}
