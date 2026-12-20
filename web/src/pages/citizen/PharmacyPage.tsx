import { useMemo, useState } from 'react'
import { HolderLine } from '../../citizen/HolderLine'
import { ChevronLeft, ChevronRight, LoaderCircle, MapPin, MessageCircle, Moon, Navigation, Phone as PhoneIcon, Pill, Search } from 'lucide-react'
import { Link, useNavigate, useParams, useSearchParams } from 'react-router'
import { ReserveButton } from '../../citizen/reserve/ReserveButton'
import { ReserveSheet, type ReserveTarget } from '../../citizen/reserve/ReserveSheet'
import { MapPreview } from '../../components/MapPreview'
import { Phone } from '../../components/Numbers'
import { Plural } from '../../components/Template'
import { ButtonLink } from '../../components/ui/Button'
import { Card } from '../../components/ui/Card'
import { Tag } from '../../components/ui/Chip'
import { HeroHeader } from '../../components/ui/HeroHeader'
import { IconButton } from '../../components/ui/IconButton'
import { VerifiedBadge } from '../../components/ui/VerifiedBadge'
import { StatusBadge } from '../../components/ui/StatusBadge'
import {
  getMedicine,
  getPharmacy,
  getPharmacyMedicines,
  getPharmacyStatus,
  subscribePharmacyMedicines,
  subscribePharmacyStatus,
  type Medicine,
  type Pharmacy,
  type PharmacyMedicine,
} from '../../data'
import { useLiveQuery } from '../../hooks/useLiveQuery'
import { useI18n } from '../../i18n/context'
import { directionsUrl, telUrl, whatsappUrl } from '../../lib/links'
import { isQuartier } from '../../lib/quartiers'
import { matchesQuery, namesakeIds } from '../../lib/search'

function medicineLabel(m: Pick<Medicine, 'name' | 'form'>): string {
  return m.form ? `${m.name} · ${m.form}` : m.name
}

function MedicineList({
  medicines,
  error,
  pharmacy,
  canReserve,
  onReserve,
}: {
  medicines: PharmacyMedicine[] | null
  error: boolean
  pharmacy: Pharmacy
  canReserve: boolean
  onReserve: (target: ReserveTarget) => void
}) {
  const { t } = useI18n()
  const [query, setQuery] = useState('')
  const namesakes = useMemo(() => namesakeIds(medicines ?? []), [medicines])
  const visible = useMemo(() => (medicines ?? []).filter((m) => matchesQuery(query, [m.name, m.dci, m.form])), [medicines, query])

  return (
    <Card className="flex flex-col gap-3">
      <div className="flex items-baseline justify-between gap-2">
        <h2 className="font-display text-lg font-extrabold">{t.citizen.availableMedicines}</h2>
        {medicines && (
          <span className="text-xs text-slate">
            <Plural n={medicines.length} forms={t.citizen.medicineCount} />
          </span>
        )}
      </div>
      {error ? (
        <p role="alert" className="text-sm font-medium text-danger">
          {t.citizen.loadError}
        </p>
      ) : medicines === null ? (
        <p role="status" className="inline-flex items-center gap-2 text-sm text-slate">
          <LoaderCircle size={16} className="animate-spin" aria-hidden="true" />
          {t.common.loading}
        </p>
      ) : medicines.length === 0 ? (
        <p className="text-sm text-slate">{t.citizen.noAvailable}</p>
      ) : (
        <>
          <div className="flex h-11 items-center gap-2 rounded-control bg-mist px-3 focus-within:outline-2 focus-within:outline-teal">
            <Search size={18} strokeWidth={2.2} className="shrink-0 text-teal-dark" aria-hidden="true" />
            <input
              type="search"
              aria-label={t.citizen.searchInPharmacy}
              placeholder={t.citizen.searchInPharmacy}
              className="h-full min-w-0 flex-1 bg-transparent text-sm outline-none placeholder:text-slate"
              value={query}
              onChange={(e) => setQuery(e.target.value)}
            />
          </div>
          {visible.length === 0 ? (
            <p className="text-sm text-slate">{t.citizen.noAvailableMatch}</p>
          ) : (
            <ul className="flex flex-col divide-y divide-edge">
              {visible.map((m) => (
                <li key={m.id} className="flex items-center gap-3 py-2.5">
                  <Pill size={18} aria-hidden="true" className="shrink-0 text-teal-dark" />
                  <span className="flex min-w-0 flex-1 flex-col items-start">
                    <bdi dir="ltr" className="max-w-full truncate text-sm font-semibold">
                      {medicineLabel(m)}
                    </bdi>
                    {m.dci && (
                      <bdi dir="ltr" className="max-w-full truncate text-xs text-slate">
                        {m.dci}
                      </bdi>
                    )}
                    {m.holder && namesakes.has(m.id) && <HolderLine holder={m.holder} />}
                  </span>
                  <StatusBadge status={m.level} />
                  {canReserve && (
                    <ReserveButton medicine={m.name} pharmacy={pharmacy.name} onClick={() => onReserve({ pharmacy: { id: pharmacy.id, name: pharmacy.name }, medicine: m })} />
                  )}
                </li>
              ))}
            </ul>
          )}
        </>
      )}
    </Card>
  )
}

function Details({ pharmacy, medicineId }: { pharmacy: Pharmacy; medicineId: string | null }) {
  const { t } = useI18n()
  const status = useLiveQuery(pharmacy.id, () => getPharmacyStatus(pharmacy.id), (cb) => subscribePharmacyStatus(pharmacy.id, cb))
  const medicines = useLiveQuery(pharmacy.id, () => getPharmacyMedicines(pharmacy.id), (cb) => subscribePharmacyMedicines(pharmacy.id, cb))
  const searched = useLiveQuery(medicineId, () => getMedicine(medicineId ?? ''))

  const live = status.state === 'ok' ? status.data : null
  const list = medicines.state === 'ok' ? medicines.data : null
  const wanted = searched.state === 'ok' ? searched.data : null
  const wantedLabel = wanted ? medicineLabel(wanted) : null
  const wantedLevel = wanted && list && pharmacy.stock_online ? (list.find((m) => m.id === wanted.id)?.level ?? 'out') : null
  const message = wantedLabel ? t.citizen.waMessageMedicine.replace('{medicine}', wantedLabel) : t.citizen.waMessage
  const directions = directionsUrl(pharmacy)
  // Reservations: open pharmacies only, never a demo one (nobody there to answer), subscription running.
  const canReserve = Boolean(live?.is_open) && !pharmacy.is_demo && pharmacy.stock_online
  const [reserveTarget, setReserveTarget] = useState<ReserveTarget | null>(null)

  return (
    <>
      <Card elevated className="relative z-10 mx-4 -mt-16 flex flex-col gap-3">
        <div className="flex flex-wrap items-center gap-2">
          {live ? <StatusBadge status={live.is_open ? 'open' : 'closed'} /> : <span className="text-xs text-slate">{t.common.loading}</span>}
          {live?.on_duty_today && (
            <Tag tone="soft" icon={Moon}>
              {t.home.onDuty}
            </Tag>
          )}
          {pharmacy.verified && <VerifiedBadge pill />}
          {pharmacy.is_demo && <Tag>{t.citizen.demoBadge}</Tag>}
        </div>
        {wanted && wantedLevel && (
          <div className="flex items-center gap-3 rounded-2xl bg-mist p-3">
            <div className="min-w-0 flex-1">
              <p className="text-xs text-slate">{t.pharmacyPage.yourMedicine}</p>
              <bdi dir="ltr" className="block truncate text-sm font-semibold">
                {wantedLabel}
              </bdi>
            </div>
            <StatusBadge status={wantedLevel} />
            {canReserve && wantedLevel !== 'out' && (
              <ReserveButton
                medicine={wanted.name}
                pharmacy={pharmacy.name}
                onClick={() => setReserveTarget({ pharmacy: { id: pharmacy.id, name: pharmacy.name }, medicine: wanted })}
              />
            )}
          </div>
        )}
        <div className="grid grid-cols-3 gap-2">
          {pharmacy.whatsapp && (
            <ButtonLink variant="soft" icon={MessageCircle} href={whatsappUrl(pharmacy.whatsapp, message)} target="_blank" rel="noopener noreferrer" className="px-2">
              {t.pharmacyPage.whatsapp}
            </ButtonLink>
          )}
          {pharmacy.phone && (
            <ButtonLink variant="soft" icon={PhoneIcon} href={telUrl(pharmacy.phone)} className="px-2">
              {t.pharmacyPage.call}
            </ButtonLink>
          )}
          {directions && (
            <ButtonLink variant="primary" icon={Navigation} href={directions} target="_blank" rel="noopener noreferrer" className="px-2">
              {t.pharmacyPage.directions}
            </ButtonLink>
          )}
        </div>
      </Card>

      <div className="flex flex-col gap-3 px-4 pt-4">
        <Card className="flex flex-col gap-3">
          <h2 className="font-display text-lg font-extrabold">{t.pharmacyPage.info}</h2>
          <dl className="grid grid-cols-[auto_1fr] gap-x-6 gap-y-2 text-sm">
            {isQuartier(pharmacy.quartier) && (
              <>
                <dt className="text-slate">{t.pro.quartier}</dt>
                <dd className="font-semibold">{t.quartiers[pharmacy.quartier]}</dd>
              </>
            )}
            {pharmacy.address && (
              <>
                <dt className="text-slate">{t.citizen.address}</dt>
                <dd>
                  <bdi>{pharmacy.address}</bdi>
                </dd>
              </>
            )}
            {pharmacy.phone && (
              <>
                <dt className="text-slate">{t.pro.phone}</dt>
                <dd className="font-semibold">
                  <Phone value={pharmacy.phone} />
                </dd>
              </>
            )}
          </dl>
          {pharmacy.lat != null && pharmacy.lng != null ? (
            <div className="overflow-hidden rounded-2xl" aria-label={t.pharmacyPage.location}>
              <MapPreview lat={pharmacy.lat} lng={pharmacy.lng} height={180} open={Boolean(live?.is_open)} />
            </div>
          ) : (
            <p className="inline-flex items-center gap-1.5 text-sm text-slate">
              <MapPin size={16} aria-hidden="true" />
              {t.citizen.noLocation}
            </p>
          )}
        </Card>

        {pharmacy.stock_online ? (
          <MedicineList medicines={list} error={medicines.state === 'error'} pharmacy={pharmacy} canReserve={canReserve} onReserve={setReserveTarget} />
        ) : (
          <Card>
            <h2 className="font-display text-lg font-extrabold">{t.citizen.availableMedicines}</h2>
            <p className="mt-1 text-sm text-slate">{t.citizen.stockOffline}</p>
          </Card>
        )}
      </div>

      <ReserveSheet target={reserveTarget} onClose={() => setReserveTarget(null)} />
    </>
  )
}

export function PharmacyPage() {
  const { t, dir } = useI18n()
  const navigate = useNavigate()
  const { id = '' } = useParams()
  const [params] = useSearchParams()
  const medicineId = params.get('m')
  const pharmacy = useLiveQuery(id, () => getPharmacy(id))
  const BackIcon = dir === 'rtl' ? ChevronRight : ChevronLeft
  const p = pharmacy.state === 'ok' ? pharmacy.data : null
  const place = p ? [isQuartier(p.quartier) ? t.quartiers[p.quartier] : null, p.address].filter(Boolean).join(' · ') : ''

  return (
    <div className="min-h-dvh bg-mist font-ui text-navy">
      <main className="mx-auto w-full max-w-[480px] pb-10 md:pt-6">
        <HeroHeader
          overlap
          className="md:rounded-hero"
          start={
            <IconButton
              variant="onDark"
              icon={BackIcon}
              label={t.pharmacyPage.back}
              onClick={() => navigate(medicineId ? `/m/${medicineId}` : '/')}
            />
          }
          title={p ? <bdi>{p.name}</bdi> : pharmacy.state === 'loading' ? <span className="block h-9 w-48 animate-pulse rounded-control bg-white/15" /> : undefined}
          subtitle={place ? <bdi>{place}</bdi> : undefined}
        />
        {pharmacy.state === 'error' && <p className="m-4 rounded-card bg-white p-4 text-sm font-medium text-danger">{t.citizen.loadError}</p>}
        {pharmacy.state === 'ok' && p === null && (
          <div className="m-4 flex flex-col items-start gap-2 rounded-card bg-white p-4">
            <p>{t.citizen.pharmacyNotFound}</p>
            <Link to="/" className="text-sm font-semibold text-teal-dark underline underline-offset-2">
              {t.common.backHome}
            </Link>
          </div>
        )}
        {p && <Details pharmacy={p} medicineId={medicineId} />}
      </main>
    </div>
  )
}
