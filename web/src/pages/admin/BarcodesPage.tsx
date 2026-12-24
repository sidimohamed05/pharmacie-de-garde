import { BadgeCheck, LoaderCircle, ScanBarcode, Trash2 } from 'lucide-react'
import { useCallback, useEffect, useState } from 'react'
import { Alert, Button, TextField } from '../../components/Form'
import { DateText, Ltr } from '../../components/Numbers'
import { Chip, ChipRow } from '../../components/ui/Chip'
import { BottomSheet } from '../../components/ui/BottomSheet'
import {
  adminDeleteBarcode,
  adminSetBarcode,
  getAdminBarcodeCounts,
  getAdminBarcodeDetail,
  getAdminBarcodes,
  searchMedicines,
  type AdminBarcodeCounts,
  type AdminBarcodeDetail,
  type AdminBarcodeRow,
  type BarcodeStatus,
  type FoundMedicine,
} from '../../data'
import { useI18n } from '../../i18n/context'
import { proErrorMessage } from '../../pro/errors'
import { ProPage } from '../../pro/ProPage'

const STATUSES: BarcodeStatus[] = ['disputed', 'suggested', 'confirmed', 'official']
const label = (m: { name: string; form: string | null }) => [m.name, m.form].filter(Boolean).join(' · ')

/** Supervisor: the barcode dictionary shared by every pharmacy (045). Disputed codes first; correct or delete any link. */
export default function BarcodesPage() {
  const { t } = useI18n()
  const tb = t.barcodes
  const ta = tb.admin
  const [status, setStatus] = useState<BarcodeStatus | null>('disputed')
  const [search, setSearch] = useState('')
  const [rows, setRows] = useState<AdminBarcodeRow[] | null>(null)
  const [counts, setCounts] = useState<AdminBarcodeCounts | null>(null)
  const [error, setError] = useState<string | null>(null)
  const [open, setOpen] = useState<string | null>(null)
  const [reload, setReload] = useState(0)

  useEffect(() => {
    let active = true
    const timer = window.setTimeout(() => {
      Promise.all([getAdminBarcodes(status, search), getAdminBarcodeCounts()])
        .then(([list, c]) => {
          if (!active) return
          setRows(list)
          setCounts(c)
          setError(null)
        })
        .catch((e) => active && setError(proErrorMessage(e, t)))
    }, 250)
    return () => {
      active = false
      window.clearTimeout(timer)
    }
  }, [status, search, reload, t])

  return (
    <ProPage title={ta.title} subtitle={ta.text} icon={ScanBarcode} back="/admin">
      <ChipRow label={ta.title}>
        <Chip selected={status === null} onClick={() => setStatus(null)}>
          {ta.all}
        </Chip>
        {STATUSES.map((s) => (
          <Chip key={s} selected={status === s} onClick={() => setStatus(s)}>
            {tb.status[s]}
            {counts ? ` (${counts[s]})` : ''}
          </Chip>
        ))}
      </ChipRow>
      <TextField label={ta.search} value={search} onChange={(e) => setSearch(e.target.value)} dir="auto" />
      {error && <Alert kind="error">{error}</Alert>}
      {!rows ? (
        !error && (
          <p role="status" className="inline-flex items-center gap-2 text-slate">
            <LoaderCircle size={18} aria-hidden="true" className="motion-safe:animate-spin" />
            {t.common.loading}
          </p>
        )
      ) : rows.length === 0 ? (
        <p className="rounded-card bg-white p-4 text-slate">{ta.none}</p>
      ) : (
        <ul className="grid gap-3 lg:grid-cols-2">
          {rows.map((r) => (
            <li key={r.code}>
              <button
                type="button"
                onClick={() => setOpen(r.code)}
                className="flex w-full flex-col gap-1 rounded-card bg-white p-4 text-start focus-visible:outline-2 focus-visible:outline-teal"
              >
                <span className="flex flex-wrap items-center gap-2">
                  <Ltr className="font-bold">{r.code}</Ltr>
                  <span className={`rounded-full px-2.5 py-0.5 text-xs font-semibold ${r.status === 'disputed' ? 'bg-warn-soft text-warn-ink' : 'bg-mist'}`}>{tb.status[r.status]}</span>
                </span>
                <bdi className="text-sm">{label({ name: r.medicine_name, form: r.medicine_form })}</bdi>
                <span className="text-xs text-slate">
                  {ta.pharmacies.replace('{count}', String(r.pharmacies))}
                  {r.candidates > 1 && ` · ${ta.candidates.replace('{count}', String(r.candidates))}`}
                  {' · '}
                  {ta.source[r.source]}
                  {r.first_pharmacy && ` · ${ta.firstBy.replace('{name}', r.first_pharmacy)}`}
                </span>
              </button>
            </li>
          ))}
        </ul>
      )}
      <BottomSheet open={open !== null} onClose={() => setOpen(null)} title={ta.title}>
        {open && (
          <Detail
            code={open}
            onChanged={() => {
              setOpen(null)
              setReload((n) => n + 1)
            }}
          />
        )}
      </BottomSheet>
    </ProPage>
  )
}

function Detail({ code, onChanged }: { code: string; onChanged: () => void }) {
  const { t } = useI18n()
  const tb = t.barcodes
  const ta = tb.admin
  const [detail, setDetail] = useState<AdminBarcodeDetail | null>(null)
  const [note, setNote] = useState('')
  const [query, setQuery] = useState('')
  const [found, setFound] = useState<FoundMedicine[]>([])
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<string | null>(null)
  const [confirmDelete, setConfirmDelete] = useState(false)

  const load = useCallback(() => {
    getAdminBarcodeDetail(code)
      .then(setDetail)
      .catch((e) => setError(proErrorMessage(e, t)))
  }, [code, t])
  useEffect(() => {
    load()
  }, [load])

  useEffect(() => {
    if (query.trim().length < 2) return
    let active = true
    const timer = window.setTimeout(() => {
      searchMedicines(query, 6)
        .then((list) => active && setFound(list))
        .catch(() => active && setFound([]))
    }, 250)
    return () => {
      active = false
      window.clearTimeout(timer)
    }
  }, [query])

  const run = async (action: () => Promise<void>) => {
    setBusy(true)
    setError(null)
    try {
      await action()
      onChanged()
    } catch (e) {
      setError(proErrorMessage(e, t))
      setBusy(false)
    }
  }

  if (!detail) {
    return error ? (
      <Alert kind="error">{error}</Alert>
    ) : (
      <p role="status" className="inline-flex items-center gap-2 text-slate">
        <LoaderCircle size={18} aria-hidden="true" className="motion-safe:animate-spin" />
        {t.common.loading}
      </p>
    )
  }

  // The medicines pharmacies chose, with how many.
  const chosen = new Map<string, { medicine: AdminBarcodeDetail['medicine']; n: number }>()
  for (const v of detail.votes) chosen.set(v.medicine.id, { medicine: v.medicine, n: (chosen.get(v.medicine.id)?.n ?? 0) + 1 })

  return (
    <div className="flex flex-col gap-4">
      <p className="flex flex-wrap items-center gap-2">
        <Ltr className="text-lg font-bold">{detail.code}</Ltr>
        <span className="rounded-full bg-mist px-2.5 py-0.5 text-xs font-semibold">{tb.status[detail.status]}</span>
        <span className="text-xs text-slate">{ta.source[detail.source]}</span>
      </p>
      <p className="text-sm">
        <bdi className="font-semibold">{label(detail.medicine)}</bdi>
        {detail.decided_at && detail.decided_by && <span className="text-slate"> · {ta.decidedBy.replace('{name}', detail.decided_by)}</span>}
      </p>
      {detail.note && <p className="text-sm text-slate">{detail.note}</p>}

      <section className="flex flex-col gap-2">
        <h3 className="text-sm font-semibold text-slate">{ta.votes}</h3>
        {detail.votes.length === 0 ? (
          <p className="text-sm text-slate">—</p>
        ) : (
          <ul className="flex flex-col divide-y divide-edge text-sm">
            {detail.votes.map((v) => (
              <li key={v.pharmacy_id} className="flex flex-col py-2">
                <bdi className="font-medium">{v.pharmacy}</bdi>
                <bdi className="text-slate">{label(v.medicine)}</bdi>
                <span className="text-xs text-slate">
                  <DateText day={v.at.slice(0, 10)} />
                </span>
              </li>
            ))}
          </ul>
        )}
      </section>

      <TextField label={ta.note} value={note} maxLength={300} onChange={(e) => setNote(e.target.value)} />
      {error && <Alert kind="error">{error}</Alert>}

      <section className="flex flex-col gap-2">
        {[...chosen.values()].map(({ medicine, n }) => (
          <Button key={medicine.id} type="button" variant="secondary" disabled={busy} onClick={() => void run(() => adminSetBarcode(detail.code, medicine.id, note))}>
            <BadgeCheck size={18} aria-hidden="true" />
            <span>
              {ta.decide}: <bdi>{label(medicine)}</bdi> ({n})
            </span>
          </Button>
        ))}
        <TextField label={ta.decideOther} value={query} onChange={(e) => setQuery(e.target.value)} dir="auto" />
        {query.trim().length >= 2 && (
          <ul className="flex flex-col gap-1">
            {found.map((m) => (
              <li key={m.id}>
                <button
                  type="button"
                  disabled={busy}
                  onClick={() => void run(() => adminSetBarcode(detail.code, m.id, note))}
                  className="w-full rounded-control border border-edge bg-white px-3 py-2 text-start text-sm hover:border-teal disabled:opacity-50"
                >
                  <bdi>{label(m)}</bdi>
                  {m.dci && <bdi className="text-slate"> · {m.dci}</bdi>}
                </button>
              </li>
            ))}
          </ul>
        )}
      </section>

      <section className="flex flex-col gap-2 border-t border-edge pt-3">
        {confirmDelete ? (
          <>
            <p className="text-sm font-semibold text-danger">{ta.removeConfirm}</p>
            <div className="flex gap-2">
              <Button type="button" variant="danger" loading={busy} onClick={() => void run(() => adminDeleteBarcode(detail.code, note))}>
                <Trash2 size={18} aria-hidden="true" />
                {ta.remove}
              </Button>
              <Button type="button" variant="secondary" disabled={busy} onClick={() => setConfirmDelete(false)}>
                {t.pro.removeMember.cancel}
              </Button>
            </div>
          </>
        ) : (
          <div>
            <Button type="button" variant="secondary" onClick={() => setConfirmDelete(true)}>
              <Trash2 size={18} aria-hidden="true" />
              {ta.remove}
            </Button>
          </div>
        )}
      </section>

      <section className="flex flex-col gap-1">
        <h3 className="text-sm font-semibold text-slate">{ta.log}</h3>
        <ul className="flex flex-col gap-1 text-xs text-slate">
          {detail.log.map((l, i) => (
            <li key={`${l.at}-${i}`}>
              {ta.actions[l.action as keyof typeof ta.actions] ?? l.action}
              {l.pharmacy && <> · <bdi>{l.pharmacy}</bdi></>}
              {l.medicine && <> · <bdi>{l.medicine}</bdi></>}
              {l.actor && <> · <bdi>{l.actor}</bdi></>}
              {' · '}
              <DateText day={l.at.slice(0, 10)} />
            </li>
          ))}
        </ul>
      </section>
    </div>
  )
}
