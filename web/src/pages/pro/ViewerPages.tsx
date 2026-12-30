import { Building2, ChevronLeft, ChevronRight, Eye, Link2, LoaderCircle, Settings, X } from 'lucide-react'
import { useEffect, useId, useState, type FormEvent } from 'react'
import { Link } from 'react-router'
import { Alert, TextField } from '../../components/Form'
import { Template } from '../../components/Template'
import { Button } from '../../components/ui/Button'
import { getViewerSettings, acceptViewerLink, endViewerLink, requestViewerLink, setDailySummary, type ViewerLink } from '../../data'
import { useI18n } from '../../i18n/context'
import { proErrorMessage } from '../../pro/errors'
import { useMembership } from '../../pro/membership'
import { ProPage } from '../../pro/ProPage'
import { PushSettings } from '../../pro/PushSettings'
import { useMyViewerLinks } from '../../pro/viewerLinks'
import { AccountSection } from './ProSections'

function List({ title, items, empty, children }: { title: string; items: ViewerLink[]; empty: string; children: (l: ViewerLink) => React.ReactNode }) {
  const { t } = useI18n()
  return (
    <section className="flex flex-col gap-2 rounded-card bg-white p-4">
      <h2 className="text-base font-bold">{title}</h2>
      {items.length === 0 ? (
        <p className="text-sm text-slate">{empty}</p>
      ) : (
        <ul className="flex flex-col divide-y divide-edge">
          {items.map((l) => (
            <li key={l.link_id} className="flex flex-wrap items-center gap-3 py-3">
              <span className="min-w-0 flex-1">
                <bdi className="block font-semibold">{l.name}</bdi>
                {l.quartier && <span className="text-sm text-slate">{t.quartiers[l.quartier as keyof typeof t.quartiers] ?? l.quartier}</span>}
              </span>
              {children(l)}
            </li>
          ))}
        </ul>
      )}
    </section>
  )
}

/** The pharmacies a viewer account follows: ask, answer invitations, unlink. Every link needs both sides (044). */
export function ViewerLinksPage() {
  const { t } = useI18n()
  const tl = t.viewer.links
  const { refresh } = useMembership()
  const { links, loading, reload } = useMyViewerLinks()
  const inputId = useId()
  const [target, setTarget] = useState('')
  const [busy, setBusy] = useState(false)
  const [message, setMessage] = useState<{ kind: 'success' | 'error'; text: React.ReactNode } | null>(null)
  const [confirm, setConfirm] = useState<string | null>(null)

  const run = async (action: () => Promise<unknown>, done?: (r: never) => React.ReactNode) => {
    setBusy(true)
    setMessage(null)
    try {
      const result = await action()
      await Promise.all([reload(), refresh()])
      setMessage({ kind: 'success', text: done ? done(result as never) : tl.done })
    } catch (e) {
      setMessage({ kind: 'error', text: proErrorMessage(e, t) })
    } finally {
      setBusy(false)
    }
  }

  const ask = (event: FormEvent) => {
    event.preventDefault()
    const value = target.trim()
    if (!value) return
    void run(
      async () => {
        const r = await requestViewerLink(value)
        setTarget('')
        return r
      },
      (r: { status: string; name: string }) => (
        <Template text={r.status === 'active' ? tl.askedActive : tl.askedPending} values={{ name: <bdi>{r.name}</bdi> }} />
      ),
    )
  }

  const incoming = links.filter((l) => l.direction === 'incoming')
  const outgoing = links.filter((l) => l.direction === 'outgoing')
  const active = links.filter((l) => l.direction === 'active')

  return (
    <ProPage title={tl.title} subtitle={tl.lead} icon={Link2} width="narrow">
      <form onSubmit={ask} className="flex flex-col gap-3 rounded-card bg-white p-4">
        <h2 className="text-base font-bold">{tl.askTitle}</h2>
        <p className="text-sm text-slate">{tl.askHelp}</p>
        <TextField id={inputId} label={tl.askLabel} dir="ltr" required value={target} onChange={(e) => setTarget(e.target.value)} placeholder="PH-1234" />
        <Button type="submit" loading={busy} className="self-start">
          {busy ? tl.asking : tl.askSubmit}
        </Button>
      </form>
      {message && <Alert kind={message.kind}>{message.text}</Alert>}
      {loading ? (
        <p role="status" className="inline-flex items-center gap-2 text-slate">
          <LoaderCircle size={18} aria-hidden="true" className="motion-safe:animate-spin" />
          {t.common.loading}
        </p>
      ) : (
        <>
          <List title={tl.incomingTitle} items={incoming} empty={tl.incomingEmpty}>
            {(l) => (
              <span className="flex gap-2">
                <Button disabled={busy} onClick={() => void run(() => acceptViewerLink(l.link_id), () => <Template text={tl.accepted} values={{ name: <bdi>{l.name}</bdi> }} />)}>
                  {tl.accept}
                </Button>
                <Button variant="ghost" disabled={busy} onClick={() => void run(() => endViewerLink(l.link_id))}>
                  {tl.decline}
                </Button>
              </span>
            )}
          </List>
          <List title={tl.outgoingTitle} items={outgoing} empty={tl.outgoingEmpty}>
            {(l) => (
              <Button variant="ghost" disabled={busy} onClick={() => void run(() => endViewerLink(l.link_id))}>
                <X size={16} aria-hidden="true" />
                {tl.cancel}
              </Button>
            )}
          </List>
          <List title={tl.activeTitle} items={active} empty={tl.activeEmpty}>
            {(l) =>
              confirm === l.link_id ? (
                <span className="flex w-full flex-col gap-2 rounded-control bg-mist p-3">
                  <span className="text-sm">
                    <Template text={tl.unlinkConfirm} values={{ name: <bdi>{l.name}</bdi> }} />
                  </span>
                  <span className="flex gap-2">
                    <Button
                      variant="danger"
                      disabled={busy}
                      onClick={() => {
                        setConfirm(null)
                        void run(() => endViewerLink(l.link_id))
                      }}
                    >
                      {tl.unlinkYes}
                    </Button>
                    <Button variant="ghost" onClick={() => setConfirm(null)}>
                      {tl.keep}
                    </Button>
                  </span>
                </span>
              ) : (
                <Button variant="danger" disabled={busy} onClick={() => setConfirm(l.link_id)}>
                  {tl.unlink}
                </Button>
              )
            }
          </List>
        </>
      )}
    </ProPage>
  )
}

const SECTIONS = ['stats', 'finance', 'stock', 'expiry', 'team'] as const

/** Phone: the sections of the pharmacy chosen at the top (the sidebar does this on a computer). */
export function ViewerPharmacyPage() {
  const { t, dir } = useI18n()
  const tp = t.viewer.pharmacyPage
  const { membership } = useMembership()
  const Chevron = dir === 'rtl' ? ChevronLeft : ChevronRight
  const active = membership?.status === 'active' ? membership : null
  return (
    <ProPage title={active ? <bdi>{active.pharmacy.name}</bdi> : tp.title} subtitle={tp.lead} icon={Building2} width="narrow">
      {active ? (
        <ul className="flex flex-col gap-2">
          {SECTIONS.map((key) => (
            <li key={key}>
              <Link to={key === 'finance' ? '/pro/transactions' : key === 'team' ? '/pro/attendance' : `/pro/${key}`} className="flex min-h-16 items-center gap-3 rounded-card bg-white p-4 focus-visible:outline-2 focus-visible:outline-teal">
                <span className="min-w-0 flex-1">
                  <span className="block font-bold">{key === 'team' ? t.proNav.teamHub : t.viewer.nav[key]}</span>
                  <span className="text-sm text-slate">{t.viewer.sectionHelp[key]}</span>
                </span>
                <Chevron size={18} aria-hidden="true" className="text-slate" />
              </Link>
            </li>
          ))}
        </ul>
      ) : (
        <p className="rounded-card bg-white p-4 text-slate">
          {tp.none}{' '}
          <Link to="/pro/links" className="font-semibold text-teal-dark underline">
            {t.viewer.empty.cta}
          </Link>
        </p>
      )}
    </ProPage>
  )
}

/** Viewer settings: the optional daily summary, notifications on this phone, and the account. */
export function ViewerSettingsPage() {
  const { t } = useI18n()
  const ts = t.viewer.settings
  const { membership } = useMembership()
  const [daily, setDaily] = useState<boolean | null>(null)
  const [busy, setBusy] = useState(false)
  const [message, setMessage] = useState<{ kind: 'success' | 'error'; text: string } | null>(null)
  useEffect(() => {
    let live = true
    getViewerSettings()
      .then((s) => live && setDaily(s.daily_summary))
      .catch(() => live && setDaily(false))
    return () => {
      live = false
    }
  }, [])
  const toggle = async (next: boolean) => {
    setBusy(true)
    setMessage(null)
    try {
      await setDailySummary(next)
      setDaily(next)
      setMessage({ kind: 'success', text: ts.saved })
    } catch (e) {
      setMessage({ kind: 'error', text: proErrorMessage(e, t) })
    } finally {
      setBusy(false)
    }
  }
  return (
    <ProPage title={ts.title} icon={Settings} subtitle={<span className="inline-flex items-center gap-1"><Eye size={14} aria-hidden="true" />{t.viewer.badge}</span>}>
      <div className="grid gap-4 lg:grid-cols-2 lg:items-start">
        <div className="flex min-w-0 flex-col gap-4">
          <section className="flex flex-col gap-2 rounded-card bg-white p-4">
            <h2 className="text-base font-bold">{ts.dailyTitle}</h2>
            <label className="flex min-h-11 items-center gap-3">
              <input type="checkbox" className="size-5 accent-navy" checked={daily === true} disabled={daily === null || busy} onChange={(e) => void toggle(e.target.checked)} />
              <span className="text-sm">{ts.dailyHelp}</span>
            </label>
            {message && <Alert kind={message.kind}>{message.text}</Alert>}
          </section>
          {membership?.status === 'active' && <PushSettings />}
        </div>
        <AccountSection />
      </div>
    </ProPage>
  )
}

