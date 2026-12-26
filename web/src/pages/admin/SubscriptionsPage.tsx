import { BadgeCheck, Ban, CalendarX, Check, CircleCheck, Clock, Copy, CreditCard, Gift, KeyRound, LoaderCircle, MessageCircle, Phone as PhoneIcon, Search, Wallet, type LucideIcon } from 'lucide-react'
import { useCallback, useEffect, useState, type ReactNode } from 'react'
import { AmountEcho } from '../../components/AmountEcho'
import { parseAmount } from '../../lib/amount'
import { Alert, Button, Form, TextField } from '../../components/Form'
import { DayText, Ltr, Num, Phone, Price, TimeOfDay } from '../../components/Numbers'
import { Plural, Template } from '../../components/Template'
import { BottomSheet } from '../../components/ui/BottomSheet'
import { Chip, ChipRow } from '../../components/ui/Chip'
import {
  ADMIN_PAGE,
  createActivationCode,
  getActivationCodes,
  getAdminJournal,
  getAdminSubscriptions,
  setPharmacyPrice,
  setPharmacyVerified,
  type ActivationCode,
  type AdminLogEntry,
  type AdminSubscription,
  type AdminSubscriptions,
  type NewActivationCode,
  type SubscriptionStatus,
} from '../../data'
import { useI18n } from '../../i18n/context'
import { whatsappUrl } from '../../lib/links'
import { isQuartier } from '../../lib/quartiers'
import { matchesQuery } from '../../lib/search'
import { proErrorMessage } from '../../pro/errors'
import { ProPage } from '../../pro/ProPage'

// A status is a word + an icon, never color alone.
const LOOK: Record<SubscriptionStatus, { icon: LucideIcon; className: string }> = {
  trial: { icon: Gift, className: 'bg-mist text-navy' },
  paid: { icon: CircleCheck, className: 'bg-teal-soft text-teal-dark' },
  expired: { icon: CalendarX, className: 'bg-warn-soft text-warn-ink' },
}
const CODE_LOOK: Record<ActivationCode['status'], { icon: LucideIcon; className: string }> = {
  waiting: { icon: Clock, className: 'text-warn-ink' },
  used: { icon: Check, className: 'text-teal-dark' },
  expired: { icon: CalendarX, className: 'text-slate' },
  cancelled: { icon: Ban, className: 'text-slate' },
}
const day = (iso: string) => iso.slice(0, 10) // Nouakchott time is UTC

type Action = { kind: 'code' | 'verify' | 'price'; pharmacy: AdminSubscription }

/** Supervisor: subscription of every pharmacy, activation codes, journal (023). */
export default function SubscriptionsPage() {
  const { t } = useI18n()
  const ts = t.admin.subscriptions
  const [data, setData] = useState<AdminSubscriptions | null>(null)
  const [error, setError] = useState<string | null>(null)
  const [query, setQuery] = useState('')
  const [filter, setFilter] = useState<SubscriptionStatus | null>(null)
  const [action, setAction] = useState<Action | null>(null)
  const [version, setVersion] = useState(0) // the two lists below are read again after each action

  const load = useCallback(async () => {
    try {
      setData(await getAdminSubscriptions())
      setError(null)
    } catch (e) {
      setError(proErrorMessage(e, t))
    }
    setVersion((n) => n + 1)
  }, [t])
  useEffect(() => {
    let active = true
    getAdminSubscriptions()
      .then((next) => active && setData(next))
      .catch((e) => active && setError(proErrorMessage(e, t)))
    return () => {
      active = false
    }
  }, [t])

  const found = data?.pharmacies.filter((p) => matchesQuery(query, [p.name, p.owner_name, p.owner_email, p.phone])) ?? []
  const rows = found.filter((p) => !filter || p.status === filter)
  const count = (status: SubscriptionStatus) => found.filter((p) => p.status === status).length

  return (
    <ProPage title={ts.title} subtitle={ts.subtitle} icon={CreditCard} back="/pro/settings" trail={[{ label: t.proNav.settings, to: '/pro/settings' }]}>
      {error && <Alert kind="error">{error}</Alert>}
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
            <Template
              text={ts.terms}
              values={{
                price: <Price value={data.settings.price_mru} />,
                trial: <Plural n={data.settings.trial_days} forms={t.subscription.days} />,
              }}
            />
          </p>
          <div className="flex h-11 items-center gap-2 rounded-control border border-edge bg-white px-3 focus-within:outline-2 focus-within:outline-navy">
            <Search size={18} aria-hidden="true" className="shrink-0 text-slate" />
            <input
              type="search"
              aria-label={ts.search}
              placeholder={ts.search}
              className="h-full min-w-0 flex-1 !bg-transparent outline-none placeholder:text-slate"
              value={query}
              onChange={(e) => setQuery(e.target.value)}
            />
          </div>
          <ChipRow label={ts.filterLabel}>
            <Chip selected={filter === null} onClick={() => setFilter(null)}>
              <span>
                {ts.all} · <Num value={found.length} />
              </span>
            </Chip>
            {(['expired', 'trial', 'paid'] as const).map((status) => (
              <Chip key={status} selected={filter === status} icon={LOOK[status].icon} onClick={() => setFilter(status)}>
                <span>
                  {ts.status[status]} · <Num value={count(status)} />
                </span>
              </Chip>
            ))}
          </ChipRow>
          {rows.length === 0 ? (
            <p className="rounded-card bg-white p-4 text-slate">{data.pharmacies.length === 0 ? ts.empty : ts.none}</p>
          ) : (
            <ul className="grid gap-3 lg:grid-cols-2">
              {rows.map((p) => (
                <PharmacyRow key={p.pharmacy_id} p={p} onAction={(kind) => setAction({ kind, pharmacy: p })} />
              ))}
            </ul>
          )}
          <CodesList version={version} />
          <Journal version={version} />
        </>
      )}
      {data && action?.kind === 'price' && (
        <PriceSheet key={`price${action.pharmacy.pharmacy_id}`} p={action.pharmacy} defaultPrice={data.settings.price_mru} onDone={load} onClose={() => setAction(null)} />
      )}
      {data && action && action.kind !== 'price' && (
        <ActionSheet key={`${action.kind}${action.pharmacy.pharmacy_id}`} action={action} settings={data.settings} onDone={load} onClose={() => setAction(null)} />
      )}
    </ProPage>
  )
}

function PharmacyRow({ p, onAction }: { p: AdminSubscription; onAction: (kind: Action['kind']) => void }) {
  const { t } = useI18n()
  const ts = t.admin.subscriptions
  const { icon: Icon, className } = LOOK[p.status]
  return (
    <li className="flex flex-col gap-2.5 rounded-card bg-white p-4">
      <div className="flex items-start justify-between gap-3">
        <div className="min-w-0">
          <h2 className="text-base">
            <bdi>{p.name}</bdi>
          </h2>
          <p className="text-sm text-slate">
            {isQuartier(p.quartier) && t.quartiers[p.quartier]}
            {isQuartier(p.quartier) && p.phone && ' · '}
            {p.phone && <Phone value={p.phone} />}
          </p>
        </div>
        <span className={`inline-flex shrink-0 items-center gap-1.5 rounded-[10px] px-2.5 py-1.5 text-xs font-semibold ${className}`}>
          <Icon size={14} aria-hidden="true" />
          {ts.status[p.status]}
        </span>
      </div>
      <p className="text-sm">
        <Template text={p.status === 'expired' ? t.subscription.endedOn : t.subscription.endsOn} values={{ date: <DayText day={day(p.ends_at)} /> }} />
        {p.status !== 'expired' && (
          <>
            {' · '}
            <Template text={t.subscription.left} values={{ days: <Plural n={p.days_left} forms={t.subscription.days} /> }} />
          </>
        )}
      </p>
      {(p.owner_name || p.owner_email) && (
        <p className="truncate text-sm text-slate">
          <Template text={ts.owner} values={{ name: <bdi>{p.owner_name || p.owner_email}</bdi> }} />
        </p>
      )}
      {p.special_price_mru !== null && (
        <p className="text-sm font-semibold">
          <Template text={ts.special.badge} values={{ price: <Price value={p.special_price_mru} /> }} />
        </p>
      )}
      {p.verified_at && (
        <p className="inline-flex items-center gap-1.5 text-sm font-semibold text-teal-dark">
          <BadgeCheck size={16} aria-hidden="true" />
          {t.citizen.verified}
        </p>
      )}
      {p.waiting_code && (
        <p className="text-sm text-warn-ink">
          <Template text={ts.waiting} values={{ n: <Num value={p.waiting_code.number} />, date: <DayText day={day(p.waiting_code.expires_at)} /> }} />
        </p>
      )}
      <div className="mt-auto flex flex-wrap gap-2 pt-1">
        <Button type="button" onClick={() => onAction('code')}>
          <KeyRound size={18} aria-hidden="true" />
          {ts.generate}
        </Button>
        <Button type="button" variant="secondary" onClick={() => onAction('price')}>
          <Wallet size={18} aria-hidden="true" />
          {ts.special.button}
        </Button>
        <Button type="button" variant="secondary" onClick={() => onAction('verify')}>
          <BadgeCheck size={18} aria-hidden="true" />
          {p.verified_at ? ts.unverify : ts.verify}
        </Button>
      </div>
    </li>
  )
}

/** Special annual price of one pharmacy (empty = the default price). The amount is never shown outside this page and the owner's payment page. */
function PriceSheet({ p, defaultPrice, onDone, onClose }: { p: AdminSubscription; defaultPrice: number; onDone: () => Promise<void>; onClose: () => void }) {
  const { t } = useI18n()
  const ts = t.admin.subscriptions
  const [value, setValue] = useState(p.special_price_mru === null ? '' : String(p.special_price_mru))
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<string | null>(null)

  const save = async (price: number | null) => {
    setBusy(true)
    setError(null)
    try {
      await setPharmacyPrice(p.pharmacy_id, price)
      await onDone()
      onClose()
    } catch (e) {
      setError(proErrorMessage(e, t, { invalid_price: 'invalid_monthly_price' }))
      setBusy(false)
    }
  }
  const submit = (event: React.FormEvent) => {
    event.preventDefault()
    if (value.trim() === '') return void save(null)
    const number = parseAmount(value)
    if (number === null) return setError(ts.special.invalid)
    void save(number)
  }

  return (
    <BottomSheet open onClose={onClose} title={<Template text={ts.special.title} values={{ name: <bdi>{p.name}</bdi> }} />}>
      <Form onSubmit={submit} className="flex flex-col gap-3" aria-label={ts.special.title.replace('{name}', p.name)}>
        <p className="font-semibold">
          <Template text={ts.special.current} values={{ price: <Price value={p.price_mru} /> }} />
        </p>
        <p className="text-sm text-slate">
          <Template text={ts.special.hint} values={{ default: <Price value={defaultPrice} /> }} />
        </p>
        {error && <Alert kind="error">{error}</Alert>}
        <TextField label={ts.special.label} dir="ltr" inputMode="decimal" value={value} onChange={(e) => setValue(e.target.value)} hint={<AmountEcho text={value} />} />
        <div className="flex flex-wrap gap-2">
          <Button type="submit" loading={busy}>
            {ts.special.save}
          </Button>
          {p.special_price_mru !== null && (
            <Button type="button" variant="secondary" disabled={busy} onClick={() => void save(null)}>
              {ts.special.reset}
            </Button>
          )}
        </div>
      </Form>
    </BottomSheet>
  )
}

/** Confirmation, then (for a code) the code itself, shown this one time. */
function ActionSheet({ action, settings, onDone, onClose }: { action: Action; settings: AdminSubscriptions['settings']; onDone: () => Promise<void>; onClose: () => void }) {
  const { t } = useI18n()
  const ts = t.admin.subscriptions
  const { kind, pharmacy: p } = action
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<string | null>(null)
  const [made, setMade] = useState<NewActivationCode | null>(null)
  const [copied, setCopied] = useState(false)
  const name = <bdi>{p.name}</bdi>

  const confirm = async () => {
    setBusy(true)
    setError(null)
    try {
      if (kind === 'code') setMade(await createActivationCode(p.pharmacy_id))
      else await setPharmacyVerified(p.pharmacy_id, !p.verified_at)
      void onDone()
      if (kind === 'verify') onClose()
    } catch (e) {
      setError(proErrorMessage(e, t))
    }
    setBusy(false)
  }

  if (made) {
    return (
      <BottomSheet open onClose={onClose} title={<Template text={ts.onceTitle} values={{ n: <Num value={made.number} /> }} />}>
        <p className="font-semibold">{name}</p>
        <p className="my-3 rounded-control bg-mist p-4 text-center font-display text-[26px] font-extrabold tracking-wider select-all">
          <Ltr>{made.code}</Ltr>
        </p>
        <p className="text-sm">
          <Template text={ts.onceText} values={{ date: <DayText day={day(made.expires_at)} /> }} />
        </p>
        <div className="mt-4 flex flex-wrap gap-2">
          <Button
            type="button"
            onClick={async () => {
              try {
                await navigator.clipboard.writeText(made.code)
                setCopied(true)
              } catch {
                // Clipboard blocked: the code stays visible and selectable.
              }
            }}
          >
            {copied ? <Check size={18} aria-hidden="true" /> : <Copy size={18} aria-hidden="true" />}
            <span aria-live="polite">{copied ? ts.copied : ts.copy}</span>
          </Button>
          {p.phone && (
            <a
              href={whatsappUrl(p.phone, ts.message.replace('{name}', p.name).replace('{code}', made.code))}
              target="_blank"
              rel="noopener noreferrer"
              className="inline-flex h-11 items-center gap-2 rounded-control border border-edge px-4 font-medium hover:border-teal hover:bg-teal-soft"
            >
              <MessageCircle size={18} aria-hidden="true" />
              {ts.send}
            </a>
          )}
        </div>
      </BottomSheet>
    )
  }

  return (
    <BottomSheet open onClose={onClose} title={kind === 'code' ? <Template text={ts.confirmTitle} values={{ name }} /> : p.verified_at ? ts.unverify : ts.verify}>
      <div className="flex flex-col gap-3 text-[15px]">
        {kind === 'code' ? (
          <p>
            <Template text={ts.confirmText} values={{ days: <Plural n={settings.period_days} forms={t.subscription.days} />, price: <Price value={p.price_mru} /> }} />
          </p>
        ) : (
          <>
            <p>
              <Template text={p.verified_at ? ts.confirmUnverify : ts.confirmVerify} values={{ name }} />
            </p>
            {!p.verified_at && p.phone && (
              <p className="inline-flex items-center gap-2 text-sm text-slate">
                <PhoneIcon size={16} aria-hidden="true" />
                <Phone value={p.phone} />
              </p>
            )}
          </>
        )}
        {kind === 'code' && p.waiting_code && (
          <Alert kind="info">
            <Template text={ts.confirmReplace} values={{ n: <Num value={p.waiting_code.number} /> }} />
          </Alert>
        )}
        {error && <Alert kind="error">{error}</Alert>}
        <div className="flex gap-2">
          <Button type="button" onClick={confirm} loading={busy}>
            {kind === 'code' ? ts.generate : p.verified_at ? ts.unverify : ts.verify}
          </Button>
          <Button type="button" variant="secondary" onClick={onClose}>
            {ts.cancel}
          </Button>
        </div>
      </div>
    </BottomSheet>
  )
}

/** A folded list read page by page; read again from the start when `version` changes. */
function PagedList<T extends { id?: number; number?: number }>({
  title,
  empty,
  version,
  read,
  row,
}: {
  title: string
  empty: string
  version: number
  read: (offset: number) => Promise<T[]>
  row: (item: T) => ReactNode
}) {
  const { t } = useI18n()
  const [items, setItems] = useState<T[] | null>(null)
  const [more, setMore] = useState(false)
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<string | null>(null)

  useEffect(() => {
    let active = true
    read(0)
      .then((first) => {
        if (!active) return
        setItems(first)
        setMore(first.length === ADMIN_PAGE)
        setError(null)
      })
      .catch((e) => active && setError(proErrorMessage(e, t)))
    return () => {
      active = false
    }
  }, [read, version, t])

  const next = async () => {
    setBusy(true)
    try {
      const page = await read(items?.length ?? 0)
      setItems((list) => [...(list ?? []), ...page])
      setMore(page.length === ADMIN_PAGE)
    } catch (e) {
      setError(proErrorMessage(e, t))
    }
    setBusy(false)
  }

  return (
    <details className="rounded-card bg-white">
      <summary className="flex min-h-12 cursor-pointer items-center px-4 font-bold">{title}</summary>
      <div className="border-t border-edge">
        {error && (
          <div className="p-3">
            <Alert kind="error">{error}</Alert>
          </div>
        )}
        {items?.length === 0 && <p className="p-4 text-sm text-slate">{empty}</p>}
        <ul className="divide-y divide-edge">
          {items?.map((item) => (
            <li key={item.id ?? item.number} className="px-4 py-3 text-sm">
              {row(item)}
            </li>
          ))}
        </ul>
        {more && (
          <div className="p-3">
            <Button type="button" variant="secondary" onClick={next} loading={busy}>
              {t.admin.subscriptions.more}
            </Button>
          </div>
        )}
      </div>
    </details>
  )
}

function CodesList({ version }: { version: number }) {
  const { t } = useI18n()
  const ts = t.admin.subscriptions
  return (
    <PagedList<ActivationCode>
      title={ts.codes}
      empty={ts.noCodes}
      version={version}
      read={getActivationCodes}
      row={(c) => {
        const { icon: Icon, className } = CODE_LOOK[c.status]
        return (
          <div className="flex items-start gap-3">
            <div className="min-w-0 flex-1">
              <p className="font-semibold">
                <Template text={ts.onceTitle} values={{ n: <Num value={c.number} /> }} /> · <bdi>{c.pharmacy_name}</bdi>
              </p>
              <p className="text-slate">
                <Plural n={c.days} forms={t.subscription.days} /> · <Price value={c.price_mru} />
              </p>
              <p className="text-slate">
                <Template text={ts.codeBy} values={{ name: <bdi>{c.created_by ?? ts.deleted}</bdi>, date: <DayText day={day(c.created_at)} /> }} />
              </p>
              {c.used_at && (
                <p className="text-slate">
                  <Template text={ts.codeUsed} values={{ name: <bdi>{c.used_by ?? ts.deleted}</bdi>, date: <DayText day={day(c.used_at)} /> }} />
                </p>
              )}
            </div>
            <span className={`inline-flex shrink-0 items-center gap-1 text-xs font-semibold ${className}`}>
              <Icon size={14} aria-hidden="true" />
              {ts.codeStatus[c.status]}
            </span>
          </div>
        )
      }}
    />
  )
}

function Journal({ version }: { version: number }) {
  const { t } = useI18n()
  const ts = t.admin.subscriptions
  return (
    <PagedList<AdminLogEntry>
      title={ts.journal}
      empty={ts.noJournal}
      version={version}
      read={getAdminJournal}
      row={(e) => (
        <>
          <p className="font-semibold">
            <Template
              text={ts.actions[e.action] ?? e.action}
              values={{ target: <bdi>{e.target ?? '—'}</bdi>, into: <bdi>{e.details.into ?? '—'}</bdi>, n: <Num value={e.details.number ?? e.details.line ?? 0} /> }}
            />
          </p>
          <p className="text-slate">
            <bdi>{e.admin_name ?? ts.sqlEditor}</bdi> · <DayText day={day(e.at)} /> · <TimeOfDay iso={e.at} />
          </p>
        </>
      )}
    />
  )
}
