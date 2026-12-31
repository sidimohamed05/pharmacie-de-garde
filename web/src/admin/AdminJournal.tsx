import { useEffect, useState, type ReactNode } from 'react'
import { Alert, Button } from '../components/Form'
import { DayText, Ltr, Num, TimeOfDay } from '../components/Numbers'
import { Template } from '../components/Template'
import { ADMIN_PAGE, getAdminJournal, type AdminLogEntry } from '../data'
import { useI18n } from '../i18n/context'
import { proErrorMessage } from '../pro/errors'

const day = (iso: string) => iso.slice(0, 10) // Nouakchott time is UTC

/** A folded list read page by page; read again from the start when `version` changes. */
export function PagedList<T extends { id?: number; number?: number }>({
  title,
  empty,
  version,
  read,
  row,
  open = false,
}: {
  title: string
  empty: string
  version: number
  read: (offset: number) => Promise<T[]>
  row: (item: T) => ReactNode
  /** Unfolded from the start. */
  open?: boolean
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
    <details className="rounded-card bg-white" open={open}>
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

export function Journal({ version, open }: { version: number; open?: boolean }) {
  const { t } = useI18n()
  const ts = t.admin.subscriptions
  return (
    <PagedList<AdminLogEntry>
      title={ts.journal}
      empty={ts.noJournal}
      version={version}
      open={open}
      read={getAdminJournal}
      row={(e) => (
        <>
          <p className="font-semibold">
            <Template
              text={ts.actions[e.action] ?? e.action}
              values={{ target: <bdi>{e.target ?? '—'}</bdi>, into: <bdi>{e.details.into ?? '—'}</bdi>, n: <Num value={e.details.number ?? e.details.line ?? e.details.minutes ?? 0} /> }}
            />
          </p>
          <p className="text-slate">
            <bdi>{e.admin_name ?? (e.action === 'login_locked' ? ts.system : ts.sqlEditor)}</bdi> · <DayText day={day(e.at)} /> · <TimeOfDay iso={e.at} />
            {e.details.ip && (
              <>
                {' '}
                · <Ltr>{e.details.ip}</Ltr>
              </>
            )}
          </p>
        </>
      )}
    />
  )
}
