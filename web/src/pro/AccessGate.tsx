import { CircleAlert, Download, Lock } from 'lucide-react'
import { createContext, useContext, useEffect, useState, type ReactNode } from 'react'
import { Link, useLocation } from 'react-router'
import { Template } from '../components/Template'
import { getMySubscription, type MySubscription, isManagerRole } from '../data'
import { useI18n } from '../i18n/context'
import { StockTabs } from './HubTabs'
import type { Membership } from './membership'
import { StockInButton } from './StockInButton'

const SubscriptionContext = createContext<MySubscription | null>(null)

/** The subscription of the active pharmacy (null while loading or if unreadable). */
export function useActiveSubscription(): MySubscription | null {
  return useContext(SubscriptionContext)
}

/** Paid sections: locked on the screen when the server says the subscription gives no access (038). */
const LOCKED_PREFIXES = ['/pro/stock', '/pro/sell', '/pro/cash', '/pro/stats', '/pro/team', '/pro/attendance', '/pro/requests', '/pro/clock', '/pro/expiry']

function Banner({ sub, owner }: { sub: MySubscription; owner: boolean }) {
  const { t } = useI18n()
  const m = t.multi
  let title: string | null = null
  let text: ReactNode = null
  if (sub.state === 'grace') {
    title = m.graceTitle
    text = owner ? <Template text={m.graceText} values={{ n: String(sub.grace_days_left ?? 0) }} /> : m.graceMember
  } else if (sub.state === 'suspended') {
    title = m.suspendedTitle
    text = owner ? `${m.suspendedWhy} ${sub.suspended_reason ?? ''} · ${m.suspendedHow}` : m.lockMember
  }
  if (!title) return null
  return (
    <div role="status" className="px-4 pt-3 lg:px-8">
      <div className="mx-auto flex max-w-5xl items-start gap-3 rounded-[20px] bg-warn-soft p-3 text-sm text-navy">
        <CircleAlert size={20} aria-hidden="true" className="mt-0.5 shrink-0 text-warn-ink" />
        <div className="min-w-0 flex-1">
          <p className="font-bold">{title}</p>
          <p>{text}</p>
          {owner && (
            <Link to="/pro/subscription" className="mt-1 inline-block font-bold underline">
              {m.subscribe}
            </Link>
          )}
        </div>
      </div>
    </div>
  )
}

function Locked({ sub, owner }: { sub: MySubscription | null; owner: boolean }) {
  const { t } = useI18n()
  const m = t.multi
  // The purchases stay open when the stock is locked: the section's tabs keep them in reach.
  const stock = useLocation().pathname.startsWith('/pro/stock')
  return (
    <main className="mx-auto flex max-w-xl flex-col items-start gap-4 p-6">
      {stock && (
        <div className="flex w-full flex-col gap-3">
          <StockTabs />
          <div className="self-start empty:hidden">
            <StockInButton />
          </div>
        </div>
      )}
      <Lock size={32} aria-hidden="true" className="text-slate" />
      <h1 className="font-display text-2xl font-extrabold">{m.lockTitle}</h1>
      <p>{owner ? (sub?.state === 'none' ? m.noneText : m.lockOwner) : m.lockMember}</p>
      {owner && sub?.state === 'suspended' && sub.suspended_reason && (
        <p className="text-sm text-slate">
          {m.suspendedWhy} {sub.suspended_reason} · {m.suspendedHow}
        </p>
      )}
      {owner && (
        <div className="flex flex-wrap gap-3">
          <Link to="/pro/subscription" className="inline-flex h-12 items-center rounded-control bg-navy px-5 font-bold text-white">
            {m.subscribe}
          </Link>
          <Link to="/pro/settings" className="inline-flex h-12 items-center gap-2 rounded-control border border-edge px-5 font-semibold">
            <Download size={18} aria-hidden="true" />
            {m.exportData}
          </Link>
        </div>
      )}
    </main>
  )
}

/** Loads the subscription of the active pharmacy, shows the grace / suspension banner, locks paid sections. */
export function AccessGate({ membership, children }: { membership: Membership; children: ReactNode }) {
  const { pathname } = useLocation()
  const [sub, setSub] = useState<MySubscription | null>(null)
  useEffect(() => {
    let live = true
    const load = () =>
      getMySubscription(membership.pharmacy_id)
        .then((s) => live && setSub(s))
        .catch(() => undefined)
    setSub(null)
    void load()
    const onVisible = () => document.visibilityState === 'visible' && void load()
    document.addEventListener('visibilitychange', onVisible)
    return () => {
      live = false
      document.removeEventListener('visibilitychange', onVisible)
    }
  }, [membership.pharmacy_id])
  const owner = isManagerRole(membership.role)
  const locked = sub !== null && !sub.has_access && LOCKED_PREFIXES.some((p) => pathname.startsWith(p))
  return (
    <SubscriptionContext.Provider value={sub}>
      {sub && <Banner sub={sub} owner={owner} />}
      {locked ? <Locked sub={sub} owner={owner} /> : children}
    </SubscriptionContext.Provider>
  )
}
