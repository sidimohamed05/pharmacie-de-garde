import { ArrowLeft, ArrowRight, BriefcaseMedical, LoaderCircle, MapPin, Pill, Search } from 'lucide-react'
import { useEffect, useMemo, useState } from 'react'
import { Link, useParams, useSearchParams } from 'react-router'
import { AvailabilityStatus, DemoBadge, OnDutyBadge, OpenStatus } from '../../citizen/Badges'
import { ContactActions } from '../../citizen/ContactActions'
import { medicineLabel, PHARMACY_COLUMNS, usePharmacyStatus, type Medicine, type Pharmacy } from '../../citizen/data'
import { MapPreview } from '../../components/MapPreview'
import { Phone } from '../../components/Numbers'
import { Plural } from '../../components/Template'
import { useI18n } from '../../i18n/context'
import { isQuartier } from '../../lib/quartiers'
import { matchesQuery } from '../../lib/search'
import { supabase, supabaseConfigError } from '../../lib/supabase'

type Loaded<T> = { state: 'loading' } | { state: 'error' } | { state: 'ok'; value: T }

async function fetchPharmacy(id: string): Promise<Loaded<Pharmacy | null>> {
  const { data, error } = await supabase.from('pharmacies').select(PHARMACY_COLUMNS).eq('id', id).maybeSingle()
  // An id that is not a uuid is simply "not found".
  if (error && error.code !== '22P02') {
    console.error('[pharmacy]', error)
    return { state: 'error' }
  }
  return { state: 'ok', value: (data as Pharmacy | null) ?? null }
}

async function fetchAvailable(id: string): Promise<Medicine[]> {
  const { data, error } = await supabase
    .from('availability')
    .select('medicine:medicines(id, name, dci, form)')
    .eq('pharmacy_id', id)
    .eq('in_stock', true)
  if (error) console.error('[available]', error)
  const list = ((data as { medicine: Medicine }[] | null) ?? []).map((r) => r.medicine)
  return list.sort((a, b) => a.name.localeCompare(b.name) || (a.form ?? '').localeCompare(b.form ?? ''))
}

/** Medicines in stock at this pharmacy, kept live. */
function useAvailableMedicines(pharmacyId: string): Medicine[] | null {
  const [list, setList] = useState<{ id: string; items: Medicine[] } | null>(null)
  useEffect(() => {
    if (supabaseConfigError) return
    let active = true
    const apply = (items: Medicine[]) => {
      if (active) setList({ id: pharmacyId, items })
    }
    const reload = () => void fetchAvailable(pharmacyId).then(apply)
    reload()
    const channel = supabase
      .channel(`pharmacy-availability-${pharmacyId}`)
      .on('postgres_changes', { event: 'INSERT', schema: 'public', table: 'availability', filter: `pharmacy_id=eq.${pharmacyId}` }, reload)
      .on('postgres_changes', { event: 'UPDATE', schema: 'public', table: 'availability', filter: `pharmacy_id=eq.${pharmacyId}` }, reload)
      // DELETE events cannot be filtered: match the pharmacy here.
      .on('postgres_changes', { event: 'DELETE', schema: 'public', table: 'availability' }, (payload) => {
        if ((payload.old as { pharmacy_id?: string }).pharmacy_id === pharmacyId) reload()
      })
      .subscribe()
    return () => {
      active = false
      void supabase.removeChannel(channel)
    }
  }, [pharmacyId])
  return list?.id === pharmacyId ? list.items : null
}

function Details({ pharmacy, medicineId }: { pharmacy: Pharmacy; medicineId: string | null }) {
  const { t } = useI18n()
  const status = usePharmacyStatus(pharmacy.id)
  const available = useAvailableMedicines(pharmacy.id)
  const [query, setQuery] = useState('')
  const [searched, setSearched] = useState<Medicine | null>(null)

  // The medicine the citizen came for (from the map search), with its current availability.
  useEffect(() => {
    if (!medicineId) return
    let active = true
    supabase
      .from('medicines')
      .select('id, name, dci, form')
      .eq('id', medicineId)
      .maybeSingle()
      .then(({ data }) => {
        if (active) setSearched((data as Medicine | null) ?? null)
      })
    return () => {
      active = false
    }
  }, [medicineId])

  const searchedLabel = medicineId && searched?.id === medicineId ? medicineLabel(searched) : null
  const searchedAvailable = searchedLabel ? (available?.some((m) => m.id === medicineId) ?? null) : null
  const visible = useMemo(
    () => (available ?? []).filter((m) => matchesQuery(query, [m.name, m.dci, m.form])),
    [available, query],
  )

  return (
    <>
      <section className="flex flex-col gap-3 rounded-lg border border-line bg-surface p-4">
        <h1 className="inline-flex items-start gap-2 text-xl font-semibold">
          <BriefcaseMedical size={22} aria-hidden="true" className="mt-1 shrink-0 text-primary" />
          <bdi>{pharmacy.name}</bdi>
        </h1>
        <div className="flex flex-wrap items-center gap-x-4 gap-y-1">
          {status ? <OpenStatus open={status.is_open} /> : <span className="text-sm text-fg-muted">{t.common.loading}</span>}
          {status?.on_duty_today && <OnDutyBadge />}
          {pharmacy.is_demo && <DemoBadge />}
        </div>
        {searchedLabel && searchedAvailable !== null && (
          <AvailabilityStatus available={searchedAvailable} medicine={searchedLabel} />
        )}
        <dl className="grid grid-cols-[auto_1fr] gap-x-6 gap-y-1 text-sm">
          {isQuartier(pharmacy.quartier) && (
            <>
              <dt className="text-fg-muted">{t.pro.quartier}</dt>
              <dd>{t.quartiers[pharmacy.quartier]}</dd>
            </>
          )}
          {pharmacy.address && (
            <>
              <dt className="text-fg-muted">{t.citizen.address}</dt>
              <dd>
                <bdi>{pharmacy.address}</bdi>
              </dd>
            </>
          )}
          {pharmacy.phone && (
            <>
              <dt className="text-fg-muted">{t.pro.phone}</dt>
              <dd>
                <Phone value={pharmacy.phone} />
              </dd>
            </>
          )}
        </dl>
        <ContactActions pharmacy={pharmacy} medicine={searchedLabel} />
        {pharmacy.lat != null && pharmacy.lng != null ? (
          <MapPreview lat={pharmacy.lat} lng={pharmacy.lng} height={200} />
        ) : (
          <p className="inline-flex items-center gap-1 text-sm text-fg-muted">
            <MapPin size={16} aria-hidden="true" />
            {t.citizen.noLocation}
          </p>
        )}
      </section>

      <section className="flex flex-col gap-3 rounded-lg border border-line bg-surface p-4">
        <div className="flex items-center justify-between gap-2">
          <h2 className="font-semibold">{t.citizen.availableMedicines}</h2>
          {available && (
            <span className="text-sm text-fg-muted">
              <Plural n={available.length} forms={t.citizen.medicineCount} />
            </span>
          )}
        </div>
        {available === null ? (
          <p className="inline-flex items-center gap-2 text-sm text-fg-muted">
            <LoaderCircle size={16} aria-hidden="true" className="motion-safe:animate-spin" />
            {t.common.loading}
          </p>
        ) : available.length === 0 ? (
          <p className="text-sm text-fg-muted">{t.citizen.noAvailable}</p>
        ) : (
          <>
            <div className="relative">
              <Search size={18} aria-hidden="true" className="pointer-events-none absolute inset-y-0 start-3 my-auto text-fg-muted" />
              <input
                type="search"
                aria-label={t.citizen.searchInPharmacy}
                placeholder={t.citizen.searchInPharmacy}
                className="h-11 w-full rounded-md border border-line bg-surface ps-10 pe-3 placeholder:text-fg-muted focus-visible:border-primary focus-visible:outline-2 focus-visible:outline-offset-0 focus-visible:outline-primary"
                value={query}
                onChange={(e) => setQuery(e.target.value)}
              />
            </div>
            {visible.length === 0 ? (
              <p className="text-sm text-fg-muted">{t.citizen.noAvailableMatch}</p>
            ) : (
              <ul className="flex flex-col divide-y divide-line">
                {visible.map((m) => (
                  <li key={m.id} className="flex items-center gap-3 py-2">
                    <Pill size={16} aria-hidden="true" className="shrink-0 text-primary" />
                    <span className="flex min-w-0 flex-col items-start">
                      <bdi dir="ltr" className="max-w-full truncate font-medium">
                        {medicineLabel(m)}
                      </bdi>
                      {m.dci && (
                        <bdi dir="ltr" className="max-w-full truncate text-sm text-fg-muted">
                          {m.dci}
                        </bdi>
                      )}
                    </span>
                  </li>
                ))}
              </ul>
            )}
          </>
        )}
      </section>
    </>
  )
}

export function PharmacyPage() {
  const { t, dir } = useI18n()
  const { id = '' } = useParams()
  const [params] = useSearchParams()
  const medicineId = params.get('m')
  const [loaded, setLoaded] = useState<{ id: string; result: Loaded<Pharmacy | null> } | null>(null)
  const Back = dir === 'rtl' ? ArrowRight : ArrowLeft

  useEffect(() => {
    let active = true
    fetchPharmacy(id).then((result) => {
      if (active) setLoaded({ id, result })
    })
    return () => {
      active = false
    }
  }, [id])

  const result: Loaded<Pharmacy | null> = loaded?.id === id ? loaded.result : { state: 'loading' }

  return (
    <main className="mx-auto flex max-w-3xl flex-col gap-4 px-4 py-6">
      <Link
        to={medicineId ? `/citizen-old?m=${medicineId}` : '/citizen'}
        className="inline-flex items-center gap-1 self-start text-sm text-primary underline underline-offset-2"
      >
        <Back size={16} aria-hidden="true" />
        {t.citizen.backToMap}
      </Link>
      {result.state === 'loading' ? (
        <p className="inline-flex items-center gap-2 text-fg-muted">
          <LoaderCircle size={18} aria-hidden="true" className="motion-safe:animate-spin" />
          {t.common.loading}
        </p>
      ) : result.state === 'error' ? (
        <p className="text-closed">{t.citizen.loadError}</p>
      ) : result.value === null ? (
        <p>{t.citizen.pharmacyNotFound}</p>
      ) : (
        <Details pharmacy={result.value} medicineId={medicineId} />
      )}
    </main>
  )
}
