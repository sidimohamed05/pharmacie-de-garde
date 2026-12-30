import { Ban, CalendarCheck, CircleCheck, FlaskConical, Gift, LoaderCircle, Search, Store, Undo2 } from 'lucide-react'
import { useCallback, useEffect, useState, type FormEvent } from 'react'
import { Link, useLocation } from 'react-router'
import { Alert, Button, Form, TextField } from '../../components/Form'
import { DayText, Num, Phone } from '../../components/Numbers'
import { BottomSheet } from '../../components/ui/BottomSheet'
import { Chip, ChipRow } from '../../components/ui/Chip'
import {
  adminActivate,
  adminGrantTrial,
  adminSetTest,
  adminSuspend,
  adminUnsuspend,
  getAdminPharmacies,
  getPharmacyCounts,
  isIncomplete,
  type AdminIncompleteRow,
  type AdminPharmacyFilter,
  type AdminPharmacyList,
  type AdminPharmacyRow,
} from '../../data'
import { useI18n } from '../../i18n/context'
import { proErrorMessage } from '../../pro/errors'
import { useRoleLabel } from '../../pro/PharmacySwitcher'
import { ProPage } from '../../pro/ProPage'

const FILTERS: AdminPharmacyFilter[] = ['all', 'none', 'trial', 'active', 'expiring', 'grace', 'expired', 'suspended', 'test', 'incomplete']
const day = (iso: string) => iso.slice(0, 10)

type Kind = 'trial' | 'activate' | 'suspend' | 'unsuspend' | 'test'

function ActionSheet({ kind, p, onDone, onClose }: { kind: Kind; p: AdminPharmacyRow; onDone: () => void; onClose: () => void }) {
  const { t } = useI18n()
  const ta = t.adminPh
  const [days, setDays] = useState('30')
  const [start, setStart] = useState(() => new Date().toISOString().slice(0, 10))
  const [reason, setReason] = useState('')
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<string | null>(null)
  const title = { trial: ta.grantTrial, activate: ta.activate, suspend: ta.suspend, unsuspend: ta.unsuspend, test: ta.markTest }[kind]

  async function submit(event: FormEvent) {
    event.preventDefault() // otherwise the browser reloads the page and cuts the request
    if (kind === 'suspend' && !reason.trim()) {
      setError(ta.reasonRequired)
      return
    }
    setBusy(true)
    setError(null)
    try {
      const r = reason.trim() || null
      if (kind === 'trial') await adminGrantTrial(p.pharmacy_id, Math.max(1, Math.floor(Number(days) || 0)), r)
      else if (kind === 'activate') await adminActivate(p.pharmacy_id, start, r)
      else if (kind === 'suspend') await adminSuspend(p.pharmacy_id, reason.trim())
      else if (kind === 'unsuspend') await adminUnsuspend(p.pharmacy_id, r)
      else await adminSetTest(p.pharmacy_id, !p.is_test, r)
      onDone()
      onClose()
    } catch (e) {
      setError(proErrorMessage(e, t))
      setBusy(false)
    }
  }

  return (
    <BottomSheet open onClose={onClose} title={`${title} — ${p.name ?? ''}`}>
      <Form onSubmit={submit} className="flex flex-col gap-3">
        {kind === 'trial' && <TextField label={ta.days} type="number" min={1} max={365} inputMode="numeric" value={days} onChange={(e) => setDays(e.target.value)} required />}
        {kind === 'activate' && <TextField label={ta.startDate} type="date" value={start} onChange={(e) => setStart(e.target.value)} required />}
        <TextField label={ta.reason} value={reason} maxLength={300} onChange={(e) => setReason(e.target.value)} required={kind === 'suspend'} />
        {error && <Alert kind="error">{error}</Alert>}
        <div className="flex gap-2">
          <Button type="submit" loading={busy}>
            {ta.confirm}
          </Button>
          <Button type="button" variant="secondary" onClick={onClose}>
            {ta.cancel}
          </Button>
        </div>
      </Form>
    </BottomSheet>
  )
}

function Row({ p, counts, onAction }: { p: AdminPharmacyRow; counts?: { sales: number; items: number }; onAction: (k: Kind) => void }) {
  const { t } = useI18n()
  const ta = t.adminPh
  const roleLabel = useRoleLabel()
  const suspended = p.state === 'suspended'
  return (
    <li className="flex flex-col gap-2 rounded-card bg-white p-4">
      <div className="flex flex-wrap items-center gap-2">
        <h3 className="text-base font-bold">
          <Link className="underline" to={`/admin/pharmacies/${p.pharmacy_id}`}>
            {p.name}
          </Link>
        </h3>
        <span className="inline-flex items-center gap-1 rounded-full bg-mist px-2.5 py-0.5 text-xs font-semibold">
          {suspended ? <Ban size={13} aria-hidden="true" /> : <CircleCheck size={13} aria-hidden="true" />}
          {ta[p.state]}
        </span>
        {p.is_test && (
          <span className="inline-flex items-center gap-1 rounded-full bg-warn-soft px-2.5 py-0.5 text-xs font-semibold text-warn-ink">
            <FlaskConical size={13} aria-hidden="true" />
            {ta.isTest}
          </span>
        )}
      </div>
      <p className="text-sm text-slate">
        {p.quartier} · {ta.registered} <DayText day={day(p.created_at)} />
        {p.ends_at && (
          <>
            {' · '}
            {ta.endsAt} <DayText day={day(p.ends_at)} />
            {p.days_left !== null && (
              <>
                {' ('}
                {ta.daysLeft.replace('{n}', String(p.days_left))}
                {')'}
              </>
            )}
          </>
        )}
      </p>
      {counts && (
        <p className="text-sm text-slate">
          {t.adminPanel.sales}: <Num value={counts.sales} /> · {t.adminPanel.items}: <Num value={counts.items} />
        </p>
      )}
      {suspended && p.suspended_reason && <p className="text-sm text-warn-ink">{p.suspended_reason}</p>}
      <p className="text-sm">
        <Link className="font-semibold underline" to={`/admin/pharmacies/${p.pharmacy_id}`}>
          {t.adminPanel.open}
        </Link>
        {' · '}
        <Link className="font-semibold underline" to={`/admin/pharmacies/${p.pharmacy_id}/bgte`} state={{ name: p.name }}>
          {t.bgte.adminLink}
        </Link>
        {' · '}
        <Link className="font-semibold underline" to={`/admin/pharmacies/${p.pharmacy_id}/items`} state={{ name: p.name }}>
          {t.unreg.itemsLink}
        </Link>
      </p>
      <p className="text-sm">
        {ta.owner}:{' '}
        {p.owner_id ? (
          <Link className="font-semibold underline" to={`/admin/accounts/${p.owner_id}`}>
            {p.owner_name ?? p.owner_email}
          </Link>
        ) : (
          '—'
        )}
        {p.owner_phone && (
          <>
            {' · '}
            <Phone value={p.owner_phone} />
          </>
        )}
      </p>
      <ul className="flex flex-wrap gap-x-4 gap-y-1 text-xs text-slate" aria-label={ta.members}>
        {p.members.map((m) => (
          <li key={m.user_id}>
            <Link to={`/admin/accounts/${m.user_id}`} className="underline">
              {m.name}
            </Link>{' '}
            ({roleLabel(m.role)})
          </li>
        ))}
      </ul>
      <div className="flex flex-wrap gap-2 pt-1">
        <Button type="button" variant="secondary" onClick={() => onAction('trial')}>
          <Gift size={16} aria-hidden="true" />
          {ta.grantTrial}
        </Button>
        <Button type="button" variant="secondary" onClick={() => onAction('activate')}>
          <CalendarCheck size={16} aria-hidden="true" />
          {ta.activate}
        </Button>
        {suspended ? (
          <Button type="button" variant="secondary" onClick={() => onAction('unsuspend')}>
            <Undo2 size={16} aria-hidden="true" />
            {ta.unsuspend}
          </Button>
        ) : (
          <Button type="button" variant="danger" onClick={() => onAction('suspend')}>
            <Ban size={16} aria-hidden="true" />
            {ta.suspend}
          </Button>
        )}
        <Button type="button" variant="secondary" onClick={() => onAction('test')}>
          <FlaskConical size={16} aria-hidden="true" />
          {ta.markTest}
        </Button>
        <Link to="/admin/subscriptions" className="inline-flex h-11 items-center rounded-control border border-edge px-4 text-sm font-medium">
          {ta.price}
        </Link>
      </div>
    </li>
  )
}

function IncompleteRow({ r }: { r: AdminIncompleteRow }) {
  const { t } = useI18n()
  return (
    <li className="flex flex-col gap-1 rounded-card bg-white p-4">
      <h3 className="text-base font-bold">{r.name ?? r.owner_name ?? r.owner_email}</h3>
      <p className="text-sm text-slate">
        {t.adminPh.incomplete} · {r.quartier} · <DayText day={day(r.created_at)} />
      </p>
      <p className="text-sm">
        <Link className="font-semibold underline" to={`/admin/accounts/${r.user_id}`}>
          {r.owner_name ?? r.owner_email}
        </Link>
        {r.owner_phone && (
          <>
            {' · '}
            <Phone value={r.owner_phone} />
          </>
        )}
      </p>
    </li>
  )
}

/** Supervisor: every registered pharmacy with filters and subscription actions (039). */
export default function PharmaciesPage() {
  const { t } = useI18n()
  const ta = t.adminPh
  const [search, setSearch] = useState('')
  const [query, setQuery] = useState('')
  const [filter, setFilter] = useState<AdminPharmacyFilter>('all')
  const [data, setData] = useState<AdminPharmacyList | null>(null)
  const [error, setError] = useState<string | null>(null)
  const [action, setAction] = useState<{ kind: Kind; p: AdminPharmacyRow } | null>(null)
  const [version, setVersion] = useState(0)
  const [counts, setCounts] = useState<Record<string, { sales: number; items: number }>>({})
  // Set by the pharmacy page after a permanent deletion.
  const deleted = useLocation().state as { deleted?: string; filesLeft?: number } | null

  useEffect(() => {
    const ids = data?.rows.flatMap((r) => (isIncomplete(r) ? [] : [r.pharmacy_id])) ?? []
    if (ids.length === 0) return
    let active = true
    getPharmacyCounts(ids)
      .then((c) => active && setCounts(c))
      .catch(() => {}) // the list works without the counts; logged by the data layer
    return () => {
      active = false
    }
  }, [data])
  useEffect(() => {
    const id = setTimeout(() => setQuery(search), 300)
    return () => clearTimeout(id)
  }, [search])
  useEffect(() => {
    let active = true
    getAdminPharmacies(query, filter)
      .then((d) => {
        if (!active) return
        setData(d)
        setError(null)
      })
      .catch((e) => active && setError(proErrorMessage(e, t)))
    return () => {
      active = false
    }
  }, [query, filter, version, t])
  const reload = useCallback(() => setVersion((n) => n + 1), [])

  return (
    <ProPage title={ta.title} icon={Store} back="/admin" width="wide">
      {error && <Alert kind="error">{error}</Alert>}
      {deleted?.deleted && <Alert kind="success">{t.adminPanel.deletedPharmacy.replace('{name}', deleted.deleted)}</Alert>}
      {!!deleted?.filesLeft && <Alert kind="error">{t.adminPanel.filesLeft.replace('{n}', String(deleted.filesLeft))}</Alert>}
      <div className="flex h-11 items-center gap-2 rounded-control border border-edge bg-white px-3 focus-within:outline-2 focus-within:outline-navy">
        <Search size={18} aria-hidden="true" className="shrink-0 text-slate" />
        <input
          type="search"
          aria-label={ta.search}
          placeholder={ta.search}
          className="h-full min-w-0 flex-1 !bg-transparent outline-none placeholder:text-slate"
          value={search}
          onChange={(e) => setSearch(e.target.value)}
        />
      </div>
      <ChipRow label={ta.state}>
        {FILTERS.map((f) => (
          <Chip key={f} selected={filter === f} onClick={() => setFilter(f)}>
            {ta[f]}
          </Chip>
        ))}
      </ChipRow>
      {!data ? (
        !error && (
          <p role="status" className="inline-flex items-center gap-2 text-slate">
            <LoaderCircle size={18} aria-hidden="true" className="motion-safe:animate-spin" />
            {t.common.loading}
          </p>
        )
      ) : (
        <>
          <p className="text-sm text-slate">
            {ta.total}: <Num value={data.total} />
          </p>
          {data.rows.length === 0 ? (
            <p className="rounded-card bg-white p-4 text-slate">{ta.none0}</p>
          ) : (
            <ul className="grid gap-3 lg:grid-cols-2">
              {data.rows.map((r) =>
                isIncomplete(r) ? <IncompleteRow key={r.user_id} r={r} /> : <Row key={r.pharmacy_id} p={r} counts={counts[r.pharmacy_id]} onAction={(kind) => setAction({ kind, p: r })} />,
              )}
            </ul>
          )}
        </>
      )}
      {action && <ActionSheet key={`${action.kind}${action.p.pharmacy_id}`} kind={action.kind} p={action.p} onDone={reload} onClose={() => setAction(null)} />}
    </ProPage>
  )
}

