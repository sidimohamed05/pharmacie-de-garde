import { useState } from 'react'
import { HolderLine } from '../../citizen/HolderLine'
import { ChevronLeft, ChevronRight, Clock, LoaderCircle, MapPin, MessageCircle, Moon, Navigation, Phone as PhoneIcon, Pill } from 'lucide-react'
import { Link, useParams, useSearchParams } from 'react-router'
import { ReserveButton } from '../../citizen/reserve/ReserveButton'
import { ReserveSheet, type ReserveTarget } from '../../citizen/reserve/ReserveSheet'
import { HomeSearch } from '../../citizen/home/HomeSearch'
import { WayFinder } from '../../citizen/WayFinder'
import { Breadcrumb } from '../../components/Breadcrumb'
import { MapPreview } from '../../components/MapPreview'
import { Ago, Ltr, Phone, Price, TimeOfDay } from '../../components/Numbers'
import { Template } from '../../components/Template'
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
  getPharmacyHours,
  getPharmacyMedicineLevel,
  getPharmacyStatus,
  subscribeMedicineLevel,
  subscribePharmacyStatus,
  type Medicine,
  type Pharmacy,
} from '../../data'
import { useLiveQuery } from '../../hooks/useLiveQuery'
import { useConnection, useOfflineSavedAt } from '../../hooks/useOnline'
import { useBack } from '../../hooks/useBack'
import { useI18n } from '../../i18n/context'
import { directionsUrl, telUrl, whatsappUrl } from '../../lib/links'
import { isQuartier } from '../../lib/quartiers'

function medicineLabel(m: Pick<Medicine, 'name' | 'form'>): string {
  return m.form ? `${m.name} · ${m.form}` : m.name
}

/**
 * "Search for a medicine in this pharmacy": one medicine at a time, chosen from the general search,
 * then its level here (available / low / out). Never the list of what the pharmacy has (025).
 */
function MedicineLookup({
  pharmacy,
  medicineId,
  onChoose,
  canReserve,
  onReserve,
}: {
  pharmacy: Pharmacy
  medicineId: string | null
  onChoose: (medicineId: string) => void
  canReserve: boolean
  onReserve: (target: ReserveTarget) => void
}) {
  const { t } = useI18n()
  const searched = useLiveQuery(medicineId, () => getMedicine(medicineId ?? ''))
  const level = useLiveQuery(
    medicineId,
    () => getPharmacyMedicineLevel(pharmacy.id, medicineId ?? ''),
    (cb) => subscribeMedicineLevel(medicineId ?? '', cb),
    60_000,
  )
  const wanted = searched.state === 'ok' ? searched.data : null
  const answer = level.state === 'ok' ? level.data : null
  const { stale: offline } = useConnection()

  return (
    <Card className="flex flex-col gap-3">
      <h2 className="font-display text-lg font-extrabold">{t.pharmacyPage.lookupTitle}</h2>
      <HomeSearch label={t.pharmacyPage.lookupLabel} placeholder={t.pharmacyPage.lookupPlaceholder} onSelect={(m) => onChoose(m.id)} />
      {medicineId === null ? (
        <p className="text-sm text-slate">{t.pharmacyPage.lookupHint}</p>
      ) : searched.state === 'error' || level.state === 'error' ? (
        <p role="alert" className={`text-sm font-medium ${offline ? 'text-navy' : 'text-danger'}`}>
          {offline ? t.offline.noSaved : t.citizen.loadError}
        </p>
      ) : !wanted || !answer ? (
        searched.state === 'ok' && !wanted ? (
          <p className="text-sm text-slate">{t.medicine.notFound}</p>
        ) : (
          <p role="status" className="inline-flex items-center gap-2 text-sm text-slate">
            <LoaderCircle size={16} className="animate-spin" aria-hidden="true" />
            {t.common.loading}
          </p>
        )
      ) : (
        <div className="flex items-center gap-3 rounded-2xl bg-mist p-3" aria-live="polite">
          <Pill size={18} aria-hidden="true" className="shrink-0 text-teal-dark" />
          <div className="min-w-0 flex-1">
            <bdi dir="ltr" className="block truncate text-sm font-semibold">
              {medicineLabel(wanted)}
            </bdi>
            {wanted.dci && (
              <bdi dir="ltr" className="block truncate text-xs text-slate">
                {wanted.dci}
              </bdi>
            )}
            {wanted.holder && <HolderLine holder={wanted.holder} />}
            {answer.sale_price != null && answer.level && answer.level !== 'out' && (
              <span className="mt-0.5 block text-sm">
                {t.medicine.pharmacyPrice}{' '}
                <strong className="font-bold">
                  <Price value={answer.sale_price} />
                </strong>
                {wanted.official_price != null && wanted.source !== 'pharmacy' && (
                  <span className="ms-2 text-xs text-slate">
                    {t.medicine.officialPrice} <Price value={wanted.official_price} />
                  </span>
                )}
              </span>
            )}
          </div>
          {answer.level ? (
            <span className={answer.cached_at ? 'opacity-60 saturate-50' : ''}>
              <StatusBadge status={answer.level} />
            </span>
          ) : (
            <span className="text-xs text-slate">{t.pharmacyPage.levelHidden}</span>
          )}
          {canReserve && answer.level && answer.level !== 'out' && (
            <ReserveButton
              medicine={wanted.name}
              pharmacy={pharmacy.name}
              onClick={() => onReserve({ pharmacy: { id: pharmacy.id, name: pharmacy.name, phone: pharmacy.phone }, medicine: wanted })}
            />
          )}
        </div>
      )}
      {answer?.cached_at && wanted && (
        <p className="inline-flex items-center gap-1.5 text-xs text-slate">
          <Clock size={14} aria-hidden="true" />
          <Template text={t.offline.savedInfo} values={{ ago: <Ago at={answer.cached_at} /> }} />
        </p>
      )}
      {answer && !answer.stock_online && <p className="text-sm text-slate">{t.citizen.stockOffline}</p>}
    </Card>
  )
}

/** Today's hours (from the schedule). Nothing planned = "not given", never a guess. */
function TodayHours({ pharmacyId }: { pharmacyId: string }) {
  const { t } = useI18n()
  const hours = useLiveQuery(pharmacyId, () => getPharmacyHours(pharmacyId), undefined, 300_000)
  if (hours.state !== 'ok') return <dd className="text-slate">{hours.state === 'error' ? '—' : t.common.loading}</dd>
  if (hours.data.length === 0) return <dd className="text-slate">{t.pharmacyPage.hoursUnknown}</dd>
  return (
    <dd className="flex flex-col gap-0.5">
      {hours.data.map((h) => (
        <span key={`${h.starts_at}-${h.ends_at}`} className="inline-flex flex-wrap items-center gap-1.5 font-semibold">
          <Ltr className="whitespace-nowrap">
            <TimeOfDay iso={h.starts_at} /> – <TimeOfDay iso={h.ends_at} />
          </Ltr>
          {h.is_garde && <span className="text-xs font-normal text-slate">({t.home.onDuty})</span>}
        </span>
      ))}
    </dd>
  )
}

function Details({
  pharmacy,
  medicineId,
  onChooseMedicine,
}: {
  pharmacy: Pharmacy
  medicineId: string | null
  onChooseMedicine: (medicineId: string) => void
}) {
  const { t } = useI18n()
  const status = useLiveQuery(pharmacy.id, () => getPharmacyStatus(pharmacy.id), (cb) => subscribePharmacyStatus(pharmacy.id, cb))
  const searched = useLiveQuery(medicineId, () => getMedicine(medicineId ?? ''))

  const live = status.state === 'ok' ? status.data : null
  const wanted = searched.state === 'ok' ? searched.data : null
  const wantedLabel = wanted ? medicineLabel(wanted) : null
  const message = wantedLabel ? t.citizen.waMessageMedicine.replace('{medicine}', wantedLabel) : t.citizen.waMessage
  const directions = directionsUrl(pharmacy)
  // Reservations: open pharmacies only, never a demo one (nobody there to answer), subscription running.
  const canReserve = Boolean(live?.is_open) && !pharmacy.is_demo && pharmacy.stock_online
  const [reserveTarget, setReserveTarget] = useState<ReserveTarget | null>(null)
  // No connection: the status is the saved one (faded, with its time) and calling comes first.
  const { stale: offline } = useConnection()
  const savedAt = useOfflineSavedAt(offline)

  return (
    <>
      <Card elevated className="relative z-10 mx-4 -mt-16 flex flex-col gap-3">
        <div className="flex flex-wrap items-center gap-2">
          {live ? (
            <span className={offline ? 'opacity-60 saturate-50' : ''}>
              <StatusBadge status={live.is_open ? 'open' : 'closed'} />
            </span>
          ) : (
            <span className="text-xs text-slate">{status.state === 'error' ? '—' : t.common.loading}</span>
          )}
          {offline && savedAt && (
            <span className="inline-flex items-center gap-1 text-xs text-slate">
              <Clock size={14} aria-hidden="true" />
              <Template text={t.offline.seen} values={{ ago: <Ago at={savedAt} /> }} />
            </span>
          )}
          {live?.on_duty_today && (
            <Tag tone="soft" icon={Moon}>
              {t.home.onDuty}
            </Tag>
          )}
          {pharmacy.verified && <VerifiedBadge pill />}
          {pharmacy.is_demo && <Tag>{t.citizen.demoBadge}</Tag>}
        </div>
        {offline && pharmacy.phone && (
          <>
            <ButtonLink variant="dark" size="lg" icon={PhoneIcon} href={telUrl(pharmacy.phone)} fullWidth>
              {t.offline.callName.replace('{name}', pharmacy.name)}
            </ButtonLink>
            <p className="text-xs text-slate">{t.offline.callWorks}</p>
          </>
        )}
        <div className="grid grid-cols-3 gap-2">
          {pharmacy.whatsapp && (
            <ButtonLink variant="soft" icon={MessageCircle} href={whatsappUrl(pharmacy.whatsapp, message)} target="_blank" rel="noopener noreferrer" className="px-2">
              {t.pharmacyPage.whatsapp}
            </ButtonLink>
          )}
          {pharmacy.phone && !offline && (
            <ButtonLink variant="soft" icon={PhoneIcon} href={telUrl(pharmacy.phone)} className="px-2">
              {t.pharmacyPage.call}
            </ButtonLink>
          )}
          {directions && (
            <ButtonLink variant={offline ? 'soft' : 'primary'} icon={Navigation} href={directions} target="_blank" rel="noopener noreferrer" className="px-2">
              {t.pharmacyPage.directions}
            </ButtonLink>
          )}
        </div>
      </Card>

      <div className="flex flex-col gap-3 px-4 pt-4">
        <MedicineLookup
          pharmacy={pharmacy}
          medicineId={medicineId}
          onChoose={onChooseMedicine}
          canReserve={canReserve}
          onReserve={setReserveTarget}
        />
        {pharmacy.lat != null && pharmacy.lng != null && (
          <WayFinder pharmacy={{ name: pharmacy.name, lat: pharmacy.lat, lng: pharmacy.lng, maps_url: pharmacy.maps_url }} />
        )}
        <Card className="flex flex-col gap-3">
          <h2 className="font-display text-lg font-extrabold">{t.pharmacyPage.info}</h2>
          <dl className="grid grid-cols-[auto_1fr] gap-x-6 gap-y-2 text-sm">
            <dt className="text-slate">{t.pharmacyPage.hoursToday}</dt>
            <TodayHours pharmacyId={pharmacy.id} />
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

      </div>

      <ReserveSheet target={reserveTarget} onClose={() => setReserveTarget(null)} />
    </>
  )
}

export function PharmacyPage() {
  const { t, dir } = useI18n()
  const { id = '' } = useParams()
  const [params, setParams] = useSearchParams()
  const medicineId = params.get('m')
  const pharmacy = useLiveQuery(id, () => getPharmacy(id))
  const BackIcon = dir === 'rtl' ? ChevronRight : ChevronLeft
  const goBack = useBack(medicineId ? `/m/${medicineId}` : '/')
  const p = pharmacy.state === 'ok' ? pharmacy.data : null
  const place = p ? [isQuartier(p.quartier) ? t.quartiers[p.quartier] : null, p.address].filter(Boolean).join(' · ') : ''

  return (
    <div className="min-h-dvh bg-mist font-ui text-navy">
      <main className="mx-auto w-full max-w-[480px] pb-10 md:pt-6">
        <div className="px-4 pb-3">
          <Breadcrumb
            trail={[{ label: t.home.navHome, to: '/' }, ...(medicineId ? [{ label: t.medicine.crumb, to: `/m/${medicineId}` }] : [])]}
            current={p ? <bdi>{p.name}</bdi> : '…'}
          />
        </div>
        <HeroHeader
          overlap
          className="md:rounded-hero"
          start={
            <IconButton
              variant="onDark"
              icon={BackIcon}
              label={t.pharmacyPage.back}
              onClick={goBack}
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
        {p && <Details pharmacy={p} medicineId={medicineId} onChooseMedicine={(m) => setParams({ m }, { replace: true })} />}
      </main>
    </div>
  )
}
