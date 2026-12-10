import { CircleCheck, CircleX, LogIn, LogOut, ScanBarcode, ScanFace, TriangleAlert, Users } from 'lucide-react'
import type { ReactNode } from 'react'
import { Link } from 'react-router'
import { useAuth } from '../auth/context'
import { usePharmacyStatus } from '../citizen/data'
import { Num, TimeOfDay } from '../components/Numbers'
import { Template } from '../components/Template'
import { useI18n } from '../i18n/context'
import type { Membership } from './membership'
import { useMyPresence, usePresentCount, useStockAlerts } from './summary'

const tileClass = 'flex min-w-0 flex-col gap-1 rounded-lg border border-line bg-surface p-3 text-start'

function Tile({ label, children }: { label: string; children: ReactNode }) {
  return (
    <div className={tileClass}>
      <span className="truncate text-xs text-fg-muted">{label}</span>
      {children}
    </div>
  )
}

function Pending() {
  return <span className="h-6 w-10 rounded-sm bg-line" aria-hidden="true" />
}

/**
 * Three live tiles, on one line even on a phone: pharmacy open or closed, people present,
 * and (owner) medicines low or out of stock, which opens the stock with that filter.
 */
export function SummaryTiles({ membership, onStockAlerts }: { membership: Membership; onStockAlerts: (filter: 'low' | 'out') => void }) {
  const { t } = useI18n()
  const ts = t.pro.summary
  const isOwner = membership.role === 'owner'
  const status = usePharmacyStatus(membership.pharmacy_id)
  const present = usePresentCount(membership.pharmacy_id, isOwner)
  const alerts = useStockAlerts(membership.pharmacy_id, isOwner)
  const alertCount = alerts ? alerts.low + alerts.out : 0

  return (
    <section aria-label={ts.label} className={`grid gap-2 ${isOwner ? 'grid-cols-3' : 'grid-cols-2'}`}>
      <Tile label={ts.pharmacy}>
        {status === null ? (
          <Pending />
        ) : (
          <span className={`inline-flex items-center gap-1 text-sm font-semibold ${status.is_open ? 'text-open' : 'text-fg-muted'}`}>
            {status.is_open ? <CircleCheck size={16} aria-hidden="true" className="shrink-0" /> : <CircleX size={16} aria-hidden="true" className="shrink-0" />}
            <span className="truncate">{status.is_open ? t.status.openNow : t.status.closed}</span>
          </span>
        )}
      </Tile>

      <Tile label={ts.presentNow}>
        {present === undefined ? (
          <Pending />
        ) : (
          <span className="inline-flex items-center gap-1.5">
            <Users size={16} aria-hidden="true" className="shrink-0 text-primary" />
            <span className="text-lg leading-6 font-semibold tabular-nums">{present === null ? '—' : <Num value={present} />}</span>
          </span>
        )}
      </Tile>

      {isOwner && (
        <button
          type="button"
          className={`${tileClass} hover:border-accent hover:bg-accent-soft focus-visible:outline-2 focus-visible:outline-primary disabled:cursor-default disabled:hover:border-line disabled:hover:bg-surface`}
          disabled={!alerts || alertCount === 0}
          onClick={() => alerts && onStockAlerts(alerts.low > 0 ? 'low' : 'out')}
        >
          <span className="truncate text-xs text-fg-muted">{ts.lowStock}</span>
          {alerts === undefined ? (
            <Pending />
          ) : (
            <span className={`inline-flex items-center gap-1.5 ${alertCount > 0 ? 'text-warning' : 'text-fg-muted'}`}>
              <TriangleAlert size={16} aria-hidden="true" className="shrink-0" />
              <span className="text-lg leading-6 font-semibold tabular-nums text-fg">{alerts === null ? '—' : <Num value={alertCount} />}</span>
            </span>
          )}
        </button>
      )}
    </section>
  )
}

const actionClass =
  'flex h-14 min-w-0 items-center justify-center gap-2 rounded-md px-2 text-base font-semibold focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-primary'
const primaryAction = `${actionClass} bg-primary text-white hover:bg-primary/90`
const secondaryAction = `${actionClass} border border-line bg-surface text-fg hover:border-accent hover:bg-accent-soft`
const linkClass = 'text-sm text-primary underline underline-offset-2'

/** Clock in / out (or enrol the face first) and sell, side by side; the shift line under them. */
export function QuickActions({ membership }: { membership: Membership }) {
  const { t } = useI18n()
  const { user } = useAuth()
  const me = useMyPresence(membership.pharmacy_id, user?.id)
  const enrolled = me?.face?.enrolled ?? false
  const shift = me?.shift ?? null

  return (
    <section className="flex flex-col gap-2">
      <div className="grid grid-cols-2 gap-2">
        {me === undefined ? (
          <span className={`${secondaryAction} text-fg-muted`}>{t.common.loading}</span>
        ) : !enrolled ? (
          <Link to="/pro/face" className={primaryAction}>
            <ScanFace size={20} aria-hidden="true" className="shrink-0" />
            <span className="truncate">{t.presence.enrollNow}</span>
          </Link>
        ) : (
          <Link to="/pro/clock" className={shift ? secondaryAction : primaryAction}>
            {shift ? <LogOut size={20} aria-hidden="true" className="shrink-0" /> : <LogIn size={20} aria-hidden="true" className="shrink-0" />}
            <span className="truncate">{shift ? t.presence.checkOut : t.presence.checkIn}</span>
          </Link>
        )}
        <Link to="/pro/sell" className={secondaryAction}>
          <ScanBarcode size={20} aria-hidden="true" className="shrink-0 text-primary" />
          <span className="truncate">{t.sell.dashboardButton}</span>
        </Link>
      </div>

      {me !== undefined && (
        <div className="flex flex-wrap items-center justify-between gap-x-4 gap-y-1">
          {!enrolled ? (
            <p className="text-sm text-fg-muted">{t.presence.enrollFirst}</p>
          ) : shift ? (
            <p className="inline-flex items-center gap-2 text-sm">
              <CircleCheck size={16} aria-hidden="true" className="shrink-0 text-open" />
              <Template text={t.presence.checkedInSince} values={{ time: <TimeOfDay iso={shift.check_in_at} /> }} />
            </p>
          ) : (
            <p className="text-sm text-fg-muted">{t.presence.notCheckedIn}</p>
          )}
          {enrolled && (
            <Link to="/pro/face" className={linkClass}>
              {t.presence.manageFace}
            </Link>
          )}
        </div>
      )}

      {membership.pharmacy.demo_mode && (
        <p className="inline-flex items-start gap-2 text-sm">
          <TriangleAlert size={16} aria-hidden="true" className="mt-0.5 shrink-0 text-warning" />
          {t.presence.demoActive}
        </p>
      )}
    </section>
  )
}
