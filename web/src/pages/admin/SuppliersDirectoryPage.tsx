import { Archive, ArchiveRestore, Ban, LoaderCircle, Merge, Pencil, Plus, TriangleAlert, Truck } from 'lucide-react'
import { useCallback, useEffect, useState } from 'react'
import { Alert, Button, Form, TextField } from '../../components/Form'
import { Num, Phone } from '../../components/Numbers'
import { BottomSheet } from '../../components/ui/BottomSheet'
import { Chip, ChipRow } from '../../components/ui/Chip'
import {
  archiveDirectoryEntry,
  getAdminDirectory,
  resolveSupplierName,
  saveDirectoryEntry,
  SUPPLIER_KINDS,
  type AdminDirectory,
  type AdminDirectoryEntry,
  type SupplierKind,
} from '../../data'
import { useI18n } from '../../i18n/context'
import { fold } from '../../lib/search'
import { proErrorMessage } from '../../pro/errors'
import { ProPage } from '../../pro/ProPage'
import { Delay } from '../../pro/purchases/DirectoryDetails'

const action = 'inline-flex min-h-10 items-center gap-1.5 rounded-control border border-edge bg-white px-3 text-sm font-bold hover:bg-mist'
const area = 'w-full rounded-control border border-edge bg-white p-3 text-navy focus-visible:border-navy focus-visible:outline-2 focus-visible:outline-navy'

type Unlinked = AdminDirectory['unlinked'][number]
type Sheet = { kind: 'edit'; entry: AdminDirectoryEntry | null; from?: Unlinked } | { kind: 'merge'; name: string }

/** Supervisor (065): the distributors entered once for every pharmacy, and the names pharmacies added that are not there. */
export default function SuppliersDirectoryPage() {
  const { t } = useI18n()
  const td = t.directory
  const [data, setData] = useState<AdminDirectory | null>(null)
  const [query, setQuery] = useState('')
  const [sheet, setSheet] = useState<Sheet | null>(null)
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<string | null>(null)

  const load = useCallback(async () => {
    try {
      setData(await getAdminDirectory())
    } catch (e) {
      setError(proErrorMessage(e, t))
    }
  }, [t])

  useEffect(() => {
    void load()
  }, [load])

  const run = async (change: () => Promise<unknown>) => {
    setBusy(true)
    setError(null)
    try {
      await change()
      setSheet(null)
      await load()
    } catch (e) {
      setSheet(null)
      setError(proErrorMessage(e, t))
    }
    setBusy(false)
  }

  const needle = fold(query.trim())
  const shown = (data?.entries ?? []).filter((d) => !needle || fold([d.name, ...d.aliases].join(' ')).includes(needle))

  return (
    <ProPage title={td.adminTitle} subtitle={td.adminText} icon={Truck} back="/admin">
      {error && <Alert kind="error">{error}</Alert>}
      {!data ? (
        !error && (
          <p role="status" className="inline-flex items-center gap-2 text-slate">
            <LoaderCircle size={18} aria-hidden="true" className="motion-safe:animate-spin" />
            {t.common.loading}
          </p>
        )
      ) : (
        <div className="fields-clear contents">
          <p className="rounded-card border border-edge bg-white p-3 text-sm">
            {td.customersCount}: <strong><Num value={data.customers} /></strong>
          </p>

          {data.unlinked.length > 0 && (
            <section className="flex flex-col gap-2">
              <h2 className="text-lg font-bold">
                {td.unlinked} (<Num value={data.unlinked.length} />)
              </h2>
              <ul className="grid gap-2 lg:grid-cols-2">
                {data.unlinked.map((u) => (
                  <li key={u.name} className="flex flex-col gap-2 rounded-card border border-edge bg-white p-3">
                    <p className="flex flex-wrap justify-between gap-2">
                      <bdi className="font-bold break-words">{u.name}</bdi>
                      <span className="text-sm text-slate">
                        {td.pharmacies}: <Num value={u.pharmacies} />
                      </span>
                    </p>
                    <div className="flex flex-wrap gap-2">
                      <button type="button" className={action} onClick={() => setSheet({ kind: 'edit', entry: null, from: u })}>
                        <Plus size={16} aria-hidden="true" />
                        {td.addToDirectory}
                      </button>
                      <button type="button" className={action} onClick={() => setSheet({ kind: 'merge', name: u.name })}>
                        <Merge size={16} aria-hidden="true" />
                        {td.merge}
                      </button>
                      <button type="button" disabled={busy} className={action} onClick={() => void run(() => resolveSupplierName(u.name, null))}>
                        <Ban size={16} aria-hidden="true" />
                        {td.dismiss}
                      </button>
                    </div>
                  </li>
                ))}
              </ul>
            </section>
          )}

          <div className="flex flex-wrap items-end gap-2">
            <div className="min-w-52 flex-1">
              <TextField label={t.purchases.searchSupplier} type="search" dir="auto" value={query} onChange={(e) => setQuery(e.target.value)} />
            </div>
            <Button type="button" onClick={() => setSheet({ kind: 'edit', entry: null })}>
              <Plus size={20} aria-hidden="true" />
              {t.purchases.newSupplier}
            </Button>
          </div>
          {shown.length === 0 && <p className="rounded-card border border-dashed border-edge bg-white p-4 text-slate">{td.empty}</p>}
          <ul className="mb-4 grid gap-3 lg:grid-cols-2">
            {shown.map((d) => (
              <li key={d.id} className={`flex flex-col gap-1.5 rounded-card border border-edge p-4 ${d.archived ? 'bg-mist text-slate' : 'bg-white'}`}>
                <p className="flex flex-wrap justify-between gap-2">
                  <bdi className="font-bold break-words">{d.name}</bdi>
                  <span className="text-sm text-slate">
                    {td.pharmacies}: <Num value={d.pharmacies} />
                  </span>
                </p>
                <p className="text-sm text-slate">
                  {td.kinds[d.kind]}
                  {d.archived && ` · ${t.purchases.archived}`}
                </p>
                {d.aliases.length > 0 && (
                  <p className="text-sm break-words text-slate">
                    {td.aliases}: <bdi>{d.aliases.join(' / ')}</bdi>
                  </p>
                )}
                {d.phones.length > 0 && (
                  <p className="flex flex-wrap gap-x-3 text-sm">
                    {d.phones.map((p) => (
                      <Phone key={p} value={p} />
                    ))}
                  </p>
                )}
                {(d.return_hours_nktt || d.return_hours_interior) && (
                  <p className="flex flex-wrap gap-x-2 text-sm text-slate">
                    <span>{td.returnDelay}:</span>
                    {d.return_hours_nktt && (
                      <span>
                        {td.nktt} <Delay hours={d.return_hours_nktt} />
                      </span>
                    )}
                    {d.return_hours_interior && (
                      <span>
                        {td.interior} <Delay hours={d.return_hours_interior} />
                      </span>
                    )}
                  </p>
                )}
                {d.check_note && (
                  <p className="flex items-start gap-1.5 rounded-control bg-warn-soft p-2 text-sm font-semibold">
                    <TriangleAlert size={16} aria-hidden="true" className="mt-0.5 shrink-0 text-warn-ink" />
                    <span>
                      {td.toCheck}: <bdi>{d.check_note}</bdi>
                    </span>
                  </p>
                )}
                <div className="flex flex-wrap gap-2">
                  <button type="button" className={action} onClick={() => setSheet({ kind: 'edit', entry: d })}>
                    <Pencil size={16} aria-hidden="true" />
                    {t.purchases.edit}
                  </button>
                  <button type="button" disabled={busy} className={action} onClick={() => void run(() => archiveDirectoryEntry(d.id, !d.archived))}>
                    {d.archived ? <ArchiveRestore size={16} aria-hidden="true" /> : <Archive size={16} aria-hidden="true" />}
                    {d.archived ? t.purchases.restore : t.purchases.archive}
                  </button>
                </div>
              </li>
            ))}
          </ul>
        </div>
      )}

      <BottomSheet open={sheet !== null} onClose={() => setSheet(null)} title={sheet?.kind === 'merge' ? td.merge : td.entry}>
        {sheet?.kind === 'edit' && (
          <EntryForm
            entry={sheet.entry}
            from={sheet.from}
            onSaved={() => {
              setSheet(null)
              void load()
            }}
          />
        )}
        {sheet?.kind === 'merge' && (
          <div className="flex flex-col gap-2">
            <p className="text-sm">
              {td.mergeText} <bdi className="font-bold">{sheet.name}</bdi>
            </p>
            <ul className="flex max-h-96 flex-col gap-1 overflow-y-auto">
              {(data?.entries ?? [])
                .filter((d) => !d.archived)
                .map((d) => (
                  <li key={d.id}>
                    <button type="button" disabled={busy} onClick={() => void run(() => resolveSupplierName(sheet.name, d.id))} className={`${action} w-full justify-start`}>
                      <bdi>{d.name}</bdi>
                    </button>
                  </li>
                ))}
            </ul>
          </div>
        )}
      </BottomSheet>
    </ProPage>
  )
}

const lines = (text: string) => text.split('\n').map((l) => l.trim()).filter(Boolean)

function EntryForm({ entry, from, onSaved }: { entry: AdminDirectoryEntry | null; from?: Unlinked; onSaved: () => void }) {
  const { t } = useI18n()
  const td = t.directory
  const [input, setInput] = useState({
    name: entry?.name ?? from?.name ?? '',
    aliases: entry?.aliases.join('\n') ?? '',
    activity: entry?.activity ?? '',
    address: entry?.address ?? from?.address ?? '',
    phones: entry?.phones.join('\n') ?? from?.phone ?? '',
    whatsapp: entry?.whatsapp ?? '',
    email: entry?.email ?? '',
    website: entry?.website ?? '',
    nif: entry?.nif ?? '',
    rc: entry?.rc ?? '',
    accounts: entry?.payment_accounts.join('\n') ?? '',
    nktt: entry?.return_hours_nktt ? String(entry.return_hours_nktt) : '',
    interior: entry?.return_hours_interior ? String(entry.return_hours_interior) : '',
    check: entry?.check_note ?? '',
  })
  const [kind, setKind] = useState<SupplierKind>(entry?.kind ?? 'medicines')
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<string | null>(null)
  type Key = keyof typeof input
  const set = (key: Key) => (e: { target: { value: string } }) => setInput((i) => ({ ...i, [key]: e.target.value }))

  const field = (key: Key, label: string, ltr = false, max = 200) => (
    <TextField label={label} dir={ltr ? 'ltr' : 'auto'} maxLength={max} autoComplete="off" value={input[key]} onChange={set(key)} />
  )
  const list = (key: Key, label: string) => (
    <label className="flex flex-col gap-1 text-sm font-medium">
      {label}
      <textarea rows={3} dir="auto" value={input[key]} onChange={set(key)} className={area} />
      <span className="font-normal text-slate">{td.onePerLine}</span>
    </label>
  )
  const hours = (key: Key, label: string) => (
    <TextField label={label} inputMode="numeric" dir="ltr" autoComplete="off" value={input[key]} onChange={(e) => setInput((i) => ({ ...i, [key]: e.target.value.replace(/\D/g, '').slice(0, 4) }))} />
  )

  return (
    <Form
      onSubmit={async (e) => {
        e.preventDefault()
        if (busy) return
        setBusy(true)
        setError(null)
        try {
          await saveDirectoryEntry(entry?.id ?? null, {
            name: input.name,
            aliases: lines(input.aliases),
            kind,
            activity: input.activity,
            address: input.address,
            phones: lines(input.phones),
            whatsapp: input.whatsapp,
            email: input.email,
            website: input.website,
            nif: input.nif,
            rc: input.rc,
            payment_accounts: lines(input.accounts),
            return_hours_nktt: input.nktt ? Number(input.nktt) : null,
            return_hours_interior: input.interior ? Number(input.interior) : null,
            check_note: input.check,
          })
          onSaved()
        } catch (err) {
          setError(proErrorMessage(err, t))
          setBusy(false)
        }
      }}
      className="flex flex-col gap-3"
    >
      {field('name', t.purchases.supplierName, false, 120)}
      {list('aliases', td.aliases)}
      <ChipRow label={td.kind}>
        {SUPPLIER_KINDS.map((k) => (
          <Chip key={k} selected={kind === k} onClick={() => setKind(k)}>
            {td.kinds[k]}
          </Chip>
        ))}
      </ChipRow>
      {field('activity', td.activity)}
      {list('phones', t.purchases.phone)}
      {field('whatsapp', td.whatsapp, true, 40)}
      {field('address', t.purchases.address)}
      {field('email', td.email, true, 120)}
      {field('website', td.website, true, 120)}
      {field('nif', 'NIF', true, 40)}
      {field('rc', 'RC', true, 40)}
      {list('accounts', td.paymentAccounts)}
      {hours('nktt', `${td.returnDelay} — ${td.nktt} (${td.hours})`)}
      {hours('interior', `${td.returnDelay} — ${td.interior} (${td.hours})`)}
      {field('check', td.toCheck, false, 300)}
      {error && <Alert kind="error">{error}</Alert>}
      <Button type="submit" loading={busy} disabled={input.name.trim().length < 2}>
        {t.purchases.save}
      </Button>
    </Form>
  )
}
