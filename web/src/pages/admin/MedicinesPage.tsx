import { Combine, Eye, EyeOff, LoaderCircle, PackageSearch, Store } from 'lucide-react'
import { useCallback, useEffect, useState } from 'react'
import { Alert, Button, TextField } from '../../components/Form'
import { DayText, Price } from '../../components/Numbers'
import { Plural, Template } from '../../components/Template'
import { BottomSheet } from '../../components/ui/BottomSheet'
import { Chip, ChipRow } from '../../components/ui/Chip'
import {
  getMergeCandidates,
  getPharmacyMedicines,
  mergeMedicine,
  setMedicineHidden,
  type MergeCandidate,
  type PharmacyMedicine,
  type PharmacyMedicineFilter,
} from '../../data'
import { useI18n } from '../../i18n/context'
import { proErrorMessage } from '../../pro/errors'
import { ProPage } from '../../pro/ProPage'

const FILTERS: PharmacyMedicineFilter[] = ['all', 'visible', 'hidden']
const day = (iso: string) => iso.slice(0, 10) // Nouakchott time is UTC
const label = (m: { name: string; form: string | null }) => (m.form ? `${m.name} · ${m.form}` : m.name)

/** Supervisor: medicines added by the pharmacies (026), newest first. Hide, show again, merge into the registry. */
export default function MedicinesPage() {
  const { t } = useI18n()
  const tm = t.admin.medicines
  const [query, setQuery] = useState('')
  const [filter, setFilter] = useState<PharmacyMedicineFilter>('all')
  const [list, setList] = useState<{ total: number; items: PharmacyMedicine[] } | null>(null)
  const [error, setError] = useState<string | null>(null)
  const [notice, setNotice] = useState<string | null>(null)
  const [busyId, setBusyId] = useState<string | null>(null)
  const [more, setMore] = useState(false)
  const [merging, setMerging] = useState<PharmacyMedicine | null>(null)
  const search = query.trim().length >= 2 ? query.trim() : ''

  const load = useCallback(async () => {
    try {
      setList(await getPharmacyMedicines(search, filter))
      setError(null)
    } catch (e) {
      setError(proErrorMessage(e, t))
    }
  }, [search, filter, t])

  useEffect(() => {
    let active = true
    const timer = setTimeout(() => {
      getPharmacyMedicines(search, filter)
        .then((next) => {
          if (!active) return
          setList(next)
          setError(null)
        })
        .catch((e) => active && setError(proErrorMessage(e, t)))
    }, 250)
    return () => {
      active = false
      clearTimeout(timer)
    }
  }, [search, filter, t])

  const loadMore = async () => {
    if (!list) return
    setMore(true)
    try {
      const next = await getPharmacyMedicines(search, filter, list.items.length)
      setList({ total: next.total, items: [...list.items, ...next.items.filter((m) => !list.items.some((o) => o.id === m.id))] })
    } catch (e) {
      setError(proErrorMessage(e, t))
    }
    setMore(false)
  }

  const toggleHidden = async (m: PharmacyMedicine) => {
    if (!m.hidden && !window.confirm(tm.confirmHide.replace('{name}', label(m)))) return
    setBusyId(m.id)
    setNotice(null)
    try {
      await setMedicineHidden(m.id, !m.hidden)
      setNotice((m.hidden ? tm.shownNotice : tm.hiddenNotice).replace('{name}', label(m)))
      await load()
    } catch (e) {
      setError(proErrorMessage(e, t))
    }
    setBusyId(null)
  }

  return (
    <ProPage title={tm.title} subtitle={tm.subtitle} icon={PackageSearch} back="/pro/settings" trail={[{ label: t.proNav.settings, to: '/pro/settings' }]}>
      <p className="text-sm text-slate">{tm.intro}</p>
      <div className="flex flex-col gap-2 rounded-card border border-edge bg-white p-4">
        <TextField label={tm.search} type="search" autoComplete="off" enterKeyHint="search" value={query} onChange={(e) => setQuery(e.target.value)} />
        <ChipRow label={tm.filterLabel}>
          {FILTERS.map((f) => (
            <Chip key={f} selected={filter === f} icon={f === 'hidden' ? EyeOff : f === 'visible' ? Eye : undefined} onClick={() => setFilter(f)}>
              {tm.filters[f]}
            </Chip>
          ))}
        </ChipRow>
      </div>
      {error && <Alert kind="error">{error}</Alert>}
      {notice && <Alert kind="success">{notice}</Alert>}

      <section className="flex flex-col rounded-card border border-edge bg-white">
        <h2 className="p-4 text-lg">
          {list ? <Plural n={list.total} forms={tm.count} /> : tm.title}
        </h2>
        {list === null ? (
          !error && (
            <p role="status" className="inline-flex items-center gap-2 px-4 pb-4 text-slate">
              <LoaderCircle size={18} aria-hidden="true" className="motion-safe:animate-spin" />
              {t.common.loading}
            </p>
          )
        ) : list.items.length === 0 ? (
          <p className="px-4 pb-4 text-slate">{search ? tm.none : tm.empty}</p>
        ) : (
          <ul className="divide-y divide-edge border-t border-edge">
            {list.items.map((m) => (
              <li key={m.id} className="flex flex-col gap-2 px-4 py-3">
                <div className="flex flex-wrap items-start justify-between gap-2">
                  <div className="min-w-0">
                    <p className="font-semibold break-words">
                      <bdi dir="ltr">{label(m)}</bdi>
                    </p>
                    {m.dci && (
                      <p className="text-sm text-slate">
                        <bdi dir="ltr">{m.dci}</bdi>
                      </p>
                    )}
                  </div>
                  {m.hidden ? (
                    <span className="inline-flex shrink-0 items-center gap-1 rounded-full bg-warn-soft px-2.5 py-1 text-xs font-semibold text-warn-ink">
                      <EyeOff size={14} aria-hidden="true" />
                      {tm.hidden}
                    </span>
                  ) : (
                    <span className="inline-flex shrink-0 items-center gap-1 rounded-full bg-teal-soft px-2.5 py-1 text-xs font-semibold text-teal-dark">
                      <Eye size={14} aria-hidden="true" />
                      {tm.visible}
                    </span>
                  )}
                </div>
                <p className="flex flex-wrap items-center gap-x-3 gap-y-1 text-sm text-slate">
                  <span className="inline-flex items-center gap-1">
                    <Store size={14} aria-hidden="true" />
                    <bdi>{m.pharmacy_name ?? tm.deletedPharmacy}</bdi>
                  </span>
                  <DayText day={day(m.created_at)} />
                  <span>
                    <Plural n={m.pharmacies} forms={tm.usedBy} />
                  </span>
                </p>
                <div className="flex flex-wrap gap-2">
                  <Button type="button" variant="secondary" loading={busyId === m.id} loadingLabel={t.common.loading} onClick={() => void toggleHidden(m)}>
                    {m.hidden ? <Eye size={18} aria-hidden="true" /> : <EyeOff size={18} aria-hidden="true" />}
                    {m.hidden ? tm.show : tm.hide}
                  </Button>
                  <Button type="button" variant="secondary" onClick={() => setMerging(m)}>
                    <Combine size={18} aria-hidden="true" />
                    {tm.merge}
                  </Button>
                </div>
              </li>
            ))}
          </ul>
        )}
        {list && list.items.length < list.total && (
          <div className="border-t border-edge p-3">
            <Button type="button" variant="secondary" loading={more} loadingLabel={t.common.loading} onClick={() => void loadMore()}>
              {tm.more}
            </Button>
          </div>
        )}
      </section>

      {merging && (
        <MergeSheet
          key={merging.id}
          medicine={merging}
          onClose={() => setMerging(null)}
          onMerged={async (into) => {
            setMerging(null)
            setNotice(tm.mergedNotice.replace('{name}', label(merging)).replace('{into}', label(into)))
            await load()
          }}
        />
      )}
    </ProPage>
  )
}

/** Choose the registry medicine, then confirm. Stock, barcodes and reservations move; the copy is deleted. */
function MergeSheet({
  medicine,
  onClose,
  onMerged,
}: {
  medicine: PharmacyMedicine
  onClose: () => void
  onMerged: (into: MergeCandidate) => Promise<void>
}) {
  const { t } = useI18n()
  const tm = t.admin.medicines
  const [query, setQuery] = useState('')
  const [candidates, setCandidates] = useState<MergeCandidate[] | null>(null)
  const [chosen, setChosen] = useState<MergeCandidate | null>(null)
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<string | null>(null)
  const search = query.trim().length >= 2 ? query.trim() : ''

  useEffect(() => {
    let active = true
    const timer = setTimeout(() => {
      getMergeCandidates(medicine.id, search)
        .then((list) => active && setCandidates(list))
        .catch((e) => active && setError(proErrorMessage(e, t)))
    }, 250)
    return () => {
      active = false
      clearTimeout(timer)
    }
  }, [medicine.id, search, t])

  const merge = async () => {
    if (!chosen) return
    setBusy(true)
    setError(null)
    try {
      await mergeMedicine(medicine.id, chosen.id)
      await onMerged(chosen)
    } catch (e) {
      setError(proErrorMessage(e, t))
      setBusy(false)
    }
  }

  return (
    <BottomSheet open onClose={onClose} title={tm.mergeTitle}>
      <div className="flex flex-col gap-3">
        <p className="text-sm">
          <Template text={tm.mergeFrom} values={{ name: <bdi dir="ltr" className="font-semibold">{label(medicine)}</bdi> }} />
        </p>
        {chosen ? (
          <>
            <p className="rounded-control bg-teal-soft p-3 text-sm">
              <Template text={tm.mergeInto} values={{ name: <bdi dir="ltr" className="font-semibold">{label(chosen)}</bdi> }} />
            </p>
            <Alert kind="info">{tm.mergeConfirm}</Alert>
            {error && <Alert kind="error">{error}</Alert>}
            <div className="flex flex-wrap gap-2">
              <Button type="button" loading={busy} loadingLabel={t.common.loading} onClick={() => void merge()}>
                <Combine size={18} aria-hidden="true" />
                {tm.mergeButton}
              </Button>
              <Button type="button" variant="secondary" onClick={() => setChosen(null)}>
                {tm.back}
              </Button>
            </div>
          </>
        ) : (
          <>
            <TextField label={tm.mergeSearch} type="search" autoComplete="off" value={query} onChange={(e) => setQuery(e.target.value)} hint={tm.mergeHint} />
            {error && <Alert kind="error">{error}</Alert>}
            {candidates === null ? (
              <p role="status" className="text-slate">
                {t.common.loading}
              </p>
            ) : candidates.length === 0 ? (
              <p className="text-slate">{tm.noCandidate}</p>
            ) : (
              <ul className="flex flex-col divide-y divide-edge rounded-control border border-edge">
                {candidates.map((c) => (
                  <li key={c.id}>
                    <button type="button" onClick={() => setChosen(c)} className="flex min-h-12 w-full flex-col items-start gap-0.5 px-3 py-2 text-start hover:bg-teal-soft">
                      <bdi dir="ltr" className="font-semibold">
                        {label(c)}
                      </bdi>
                      <span className="text-sm text-slate">
                        <bdi dir="ltr">{[c.dci, c.holder].filter(Boolean).join(' · ')}</bdi>
                        {c.official_price !== null && (
                          <>
                            {' · '}
                            <Price value={c.official_price} />
                          </>
                        )}
                      </span>
                    </button>
                  </li>
                ))}
              </ul>
            )}
          </>
        )}
      </div>
    </BottomSheet>
  )
}
