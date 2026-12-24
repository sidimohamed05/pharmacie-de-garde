import { Eye, LoaderCircle } from 'lucide-react'
import { useState, type FormEvent, type ReactNode } from 'react'
import { Alert, TextField } from '../components/Form'
import { Phone } from '../components/Numbers'
import { Template } from '../components/Template'
import { Button } from '../components/ui/Button'
import { acceptViewerLink, endViewerLink, inviteViewer, type PharmacyViewerLink } from '../data'
import { useI18n } from '../i18n/context'
import { proErrorMessage } from './errors'
import { usePharmacyViewerLinks } from './viewerLinks'

/**
 * Owner: the viewers of the pharmacy (044). A viewer is a separate account that only reads; every link needs
 * the owner's agreement: answer their requests, invite one by phone or email, unlink at any time.
 */
export function ViewerLinksPanel({ pharmacyId }: { pharmacyId: string }) {
  const { t } = useI18n()
  const to = t.viewer.owner
  const { links, loading, reload } = usePharmacyViewerLinks(pharmacyId)
  const [contact, setContact] = useState('')
  const [busy, setBusy] = useState(false)
  const [message, setMessage] = useState<{ kind: 'success' | 'error'; text: ReactNode } | null>(null)
  const [confirm, setConfirm] = useState<string | null>(null)

  const run = async (action: () => Promise<unknown>, done?: (result: never) => ReactNode) => {
    setBusy(true)
    setMessage(null)
    try {
      const result = await action()
      await reload()
      setMessage(done ? { kind: 'success', text: done(result as never) } : null)
    } catch (e) {
      setMessage({ kind: 'error', text: proErrorMessage(e, t) })
    } finally {
      setBusy(false)
    }
  }

  const invite = (event: FormEvent) => {
    event.preventDefault()
    const value = contact.trim()
    if (!value) return
    void run(
      async () => {
        const r = await inviteViewer(pharmacyId, value)
        setContact('')
        return r
      },
      (r: { name: string | null; status: string }) => (
        <Template text={r.status === 'active' ? to.linkedNow : to.invited} values={{ name: <bdi>{r.name ?? to.unnamed}</bdi> }} />
      ),
    )
  }

  const who = (l: PharmacyViewerLink) => (
    <span className="min-w-0 flex-1">
      <bdi className="block font-semibold">{l.name ?? to.unnamed}</bdi>
      <span className="text-sm text-slate">
        {l.phone ? <Phone value={l.phone} /> : l.email ? <bdi dir="ltr">{l.email}</bdi> : null}
      </span>
    </span>
  )
  const rows = (items: PharmacyViewerLink[], empty: string, actions: (l: PharmacyViewerLink) => ReactNode) =>
    items.length === 0 ? (
      <p className="text-sm text-slate">{empty}</p>
    ) : (
      <ul className="flex flex-col divide-y divide-edge">
        {items.map((l) => (
          <li key={l.link_id} className="flex flex-wrap items-center gap-3 py-3">
            {who(l)}
            {actions(l)}
          </li>
        ))}
      </ul>
    )

  const incoming = links.filter((l) => l.direction === 'incoming')
  const outgoing = links.filter((l) => l.direction === 'outgoing')
  const active = links.filter((l) => l.direction === 'active')

  return (
    <section aria-labelledby="viewer-links-title" className="flex flex-col gap-4 rounded-card bg-white p-4 lg:col-span-2">
      <div>
        <h2 id="viewer-links-title" className="flex items-center gap-2 text-lg font-bold">
          <Eye size={20} aria-hidden="true" className="text-teal-dark" />
          {to.title}
          {incoming.length > 0 && <span className="rounded-full bg-lime px-2 text-xs leading-6 font-extrabold text-navy">{incoming.length}</span>}
        </h2>
        <p className="text-sm text-slate">{to.lead}</p>
      </div>
      {message && <Alert kind={message.kind}>{message.text}</Alert>}
      {loading ? (
        <p role="status" className="inline-flex items-center gap-2 text-slate">
          <LoaderCircle size={18} aria-hidden="true" className="motion-safe:animate-spin" />
          {t.common.loading}
        </p>
      ) : (
        <>
          <div className="flex flex-col gap-1">
            <h3 className="text-sm font-bold">{to.requestsTitle}</h3>
            {rows(incoming, to.requestsEmpty, (l) => (
              <span className="flex gap-2">
                <Button disabled={busy} onClick={() => void run(() => acceptViewerLink(l.link_id), () => <Template text={to.linkedNow} values={{ name: <bdi>{l.name ?? to.unnamed}</bdi> }} />)}>
                  {to.accept}
                </Button>
                <Button variant="ghost" disabled={busy} onClick={() => void run(() => endViewerLink(l.link_id))}>
                  {to.decline}
                </Button>
              </span>
            ))}
          </div>
          <div className="flex flex-col gap-1">
            <h3 className="text-sm font-bold">{to.activeTitle}</h3>
            {rows(active, to.activeEmpty, (l) =>
              confirm === l.link_id ? (
                <span className="flex w-full flex-col gap-2 rounded-control bg-mist p-3">
                  <span className="text-sm">
                    <Template text={to.unlinkConfirm} values={{ name: <bdi>{l.name ?? to.unnamed}</bdi> }} />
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
                      {to.unlink}
                    </Button>
                    <Button variant="ghost" onClick={() => setConfirm(null)}>
                      {t.viewer.links.keep}
                    </Button>
                  </span>
                </span>
              ) : (
                <Button variant="danger" disabled={busy} onClick={() => setConfirm(l.link_id)}>
                  {to.unlink}
                </Button>
              ),
            )}
          </div>
          {outgoing.length > 0 && (
            <div className="flex flex-col gap-1">
              <h3 className="text-sm font-bold">{to.pendingTitle}</h3>
              {rows(outgoing, '', (l) => (
                <Button variant="ghost" disabled={busy} onClick={() => void run(() => endViewerLink(l.link_id))}>
                  {to.cancel}
                </Button>
              ))}
            </div>
          )}
        </>
      )}
      <form onSubmit={invite} className="flex flex-col gap-2 border-t border-edge pt-4">
        <h3 className="text-sm font-bold">{to.inviteTitle}</h3>
        <p className="text-sm text-slate">{to.inviteHelp}</p>
        <TextField label={to.inviteLabel} dir="ltr" required value={contact} onChange={(e) => setContact(e.target.value)} />
        <Button type="submit" loading={busy} className="self-start">
          {busy ? to.inviting : to.invite}
        </Button>
      </form>
    </section>
  )
}
