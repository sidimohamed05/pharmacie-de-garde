import { useMemo, useState } from 'react'
import { BadgeCheck, Bell, ChevronLeft, ChevronRight, Clock, LoaderCircle, Map as MapIcon, Moon, Navigation, PackageSearch, Phone as PhoneIcon, Pill, Search, Store } from 'lucide-react'
import { Link, useParams } from 'react-router'
import { HolderLine } from '../../citizen/HolderLine'
import { NotInRegistryBadge } from '../../components/ui/NotInRegistryBadge'
import { ComingSoon } from '../../citizen/home/ComingSoon'
import { FEATURE_AI } from '../../lib/features'
import { LocationNote } from '../../citizen/home/LocationNote'
import { ReserveButton } from '../../citizen/reserve/ReserveButton'
import { ReserveSheet, type ReserveTarget } from '../../citizen/reserve/ReserveSheet'
import { Ago, Distance, MonthText, Num, Price, TimeOfDay } from '../../components/Numbers'
import { Plural, Template } from '../../components/Template'
import { ButtonLink } from '../../components/ui/Button'
import { Card } from '../../components/ui/Card'
import { Tag } from '../../components/ui/Chip'
import { HeroHeader } from '../../components/ui/HeroHeader'
import { IconButton } from '../../components/ui/IconButton'
import { VerifiedBadge } from '../../components/ui/VerifiedBadge'
import { StatusBadge } from '../../components/ui/StatusBadge'
import { getMedicine, getMedicineAvailability, subscribeMedicineAvailability, type Medicine, type PharmacyWithMedicine } from '../../data'
import { useGeolocation } from '../../hooks/useGeolocation'
import { useConnection } from '../../hooks/useOnline'
import { useLiveQuery } from '../../hooks/useLiveQuery'
import { useBack } from '../../hooks/useBack'
import { useI18n } from '../../i18n/context'
import { distanceMeters } from '../../lib/geo'
import { directionsUrl, telUrl } from '../../lib/links'
import { isQuartier } from '../../lib/quartiers'

const mapPath = (medicineId: string) => `/map?m=${medicineId}`

type Row = { pharmacy: PharmacyWithMedicine; distance: number | null }

function PharmacyResult({
  row,
  nearest,
  medicineId,
  medicine,
  onReserve,
  offline,
}: {
  row: Row
  nearest: boolean
  medicineId: string
  medicine: Medicine | null
  onReserve: (target: ReserveTarget) => void
  /** No connection: the call button comes first (it works on the phone network). */
  offline: boolean
}) {
  const { t } = useI18n()
  const p = row.pharmacy
  // Saved on the phone (no connection): faded, with the time it was seen.
  const cachedAt = p.cached_at ?? null
  return (
    <Card selected={nearest} className="relative focus-within:outline-2 focus-within:outline-teal">
      <div className="flex items-start justify-between gap-3">
        <div className="min-w-0">
          <Link
            to={`/p/${p.id}?m=${medicineId}`}
            className="block truncate text-base font-semibold outline-none after:absolute after:inset-0 after:rounded-card after:content-['']"
          >
            {p.name}
          </Link>
          <div className="mt-0.5 flex flex-wrap gap-x-1.5 text-xs text-slate">
            {row.distance !== null && <Distance meters={row.distance} />}
            {row.distance !== null && isQuartier(p.quartier) && <span aria-hidden="true">·</span>}
            {isQuartier(p.quartier) && <span>{t.quartiers[p.quartier]}</span>}
            {p.verified && <VerifiedBadge />}
          </div>
        </div>
        {nearest && <Tag tone="highlight">{t.medicine.nearest}</Tag>}
      </div>
      {cachedAt && (
        <p className="mt-2 inline-flex items-center gap-1.5 text-xs text-slate">
          <Clock size={14} aria-hidden="true" />
          <Template text={t.offline.seen} values={{ ago: <Ago at={cachedAt} /> }} />
        </p>
      )}
      {p.sale_price != null && (
        <p className="mt-2 text-[15px]">
          {t.medicine.pharmacyPrice}{' '}
          <strong className="font-bold">
            <Price value={p.sale_price} />
          </strong>
        </p>
      )}
      <div className={`mt-3 flex flex-wrap items-center gap-2 ${cachedAt ? '[&>span]:opacity-60 [&>span]:saturate-50' : ''}`}>
        <StatusBadge status={p.level} />
        <StatusBadge
          status="open"
          detail={p.open_until ? <Template text={t.medicine.until} values={{ time: <TimeOfDay iso={p.open_until} /> }} /> : undefined}
        />
        {p.on_duty_today && (
          <Tag tone="soft" icon={Moon}>
            {t.home.onDuty}
          </Tag>
        )}
        {p.is_demo && <Tag>{t.citizen.demoBadge}</Tag>}
        {/* Demo pharmacies have nobody to answer: no reservation there. */}
        {offline && p.phone && (
          <a
            href={telUrl(p.phone)}
            aria-label={t.offline.callName.replace('{name}', p.name)}
            className="relative z-10 ms-auto inline-flex h-11 shrink-0 items-center gap-1.5 rounded-control bg-navy px-4 text-[15px] font-bold text-white hover:brightness-110 focus-visible:outline-3 focus-visible:outline-offset-2 focus-visible:outline-teal"
          >
            <PhoneIcon size={18} strokeWidth={2.2} aria-hidden="true" />
            {t.offline.call}
          </a>
        )}
        {medicine && !p.is_demo && (
          <ReserveButton
            className={offline && p.phone ? '' : 'ms-auto'}
            medicine={medicine.name}
            pharmacy={p.name}
            onClick={() => onReserve({ pharmacy: { id: p.id, name: p.name, phone: p.phone }, medicine })}
          />
        )}
      </div>
    </Card>
  )
}

function EmptyState() {
  const { t } = useI18n()
  return (
    <Card className="flex flex-col items-center gap-3 px-6 py-8 text-center">
      <span className="flex size-16 items-center justify-center rounded-[20px] bg-mist text-navy">
        <PackageSearch size={30} strokeWidth={2} aria-hidden="true" />
      </span>
      <h2 className="font-display text-lg leading-snug font-extrabold">{t.medicine.emptyTitle}</h2>
      <p className="text-sm text-slate">{t.medicine.emptyText}</p>
      <div className="mt-2 flex flex-wrap justify-center gap-3">
        {FEATURE_AI && <ComingSoon icon={Bell} label={t.medicine.alertWhenAvailable} />}
        <Link
          to="/"
          className="inline-flex h-11 items-center gap-1.5 rounded-control px-3.5 text-[13px] font-semibold text-navy hover:bg-mist focus-visible:outline-2 focus-visible:outline-teal"
        >
          <Search size={18} strokeWidth={2} aria-hidden="true" />
          {t.medicine.searchAnother}
        </Link>
      </div>
    </Card>
  )
}

export function MedicinePage() {
  const { t, dir } = useI18n()
  const { medicineId = '' } = useParams()
  const { geo, retry } = useGeolocation()
  const BackIcon = dir === 'rtl' ? ChevronRight : ChevronLeft
  const goBack = useBack('/')
  const [reserveTarget, setReserveTarget] = useState<ReserveTarget | null>(null)
  const { stale: offline } = useConnection()

  const medicine = useLiveQuery(medicineId, () => getMedicine(medicineId))
  const availability = useLiveQuery(
    medicineId,
    () => getMedicineAvailability(medicineId),
    (onChange) => subscribeMedicineAvailability(medicineId, onChange),
  )

  const userPos = geo.state === 'ok' ? geo.pos : null
  const rows: Row[] | null = useMemo(() => {
    if (availability.state !== 'ok') return null
    const list = availability.data.map((p) => ({
      pharmacy: p,
      distance: userPos && p.lat != null && p.lng != null ? distanceMeters(userPos, { lat: p.lat, lng: p.lng }) : null,
    }))
    // Nearest first; without a position the server order (by name) is kept.
    if (userPos) list.sort((a, b) => (a.distance ?? Infinity) - (b.distance ?? Infinity))
    return list
  }, [availability, userPos])

  const target = rows?.[0]?.pharmacy ?? null // nearest (or first by name): the bottom bar's pharmacy
  const hasNearest = userPos !== null && rows !== null && rows.length > 0 && rows[0].distance !== null
  const directions = target ? directionsUrl(target) : null
  const cachedAt = rows?.find((r) => r.pharmacy.cached_at)?.pharmacy.cached_at ?? null
  const med = medicine.state === 'ok' ? medicine.data : null
  const subtitle = med ? [med.dci, med.form].filter(Boolean).join(' · ') : ''

  if (medicine.state === 'ok' && med === null) {
    return (
      <main className="mx-auto flex min-h-dvh max-w-[480px] flex-col items-start gap-4 bg-mist p-6 font-ui text-navy">
        <p className="text-base">{t.medicine.notFound}</p>
        <Link to="/" className="font-semibold text-teal-dark underline underline-offset-2">
          {t.medicine.searchAnother}
        </Link>
      </main>
    )
  }

  return (
    <div className="min-h-dvh bg-mist font-ui text-navy">
      <main className="mx-auto w-full max-w-[480px] pb-36 md:pt-6">
        <HeroHeader
          overlap
          className="md:rounded-hero"
          start={<IconButton variant="onDark" icon={BackIcon} label={t.medicine.back} onClick={goBack} />}
          end={FEATURE_AI ? <ComingSoon icon={Bell} label={t.medicine.alertMe} onDark /> : undefined}
        >
          <div className="mt-5 flex items-center gap-3.5">
            <div className="flex size-16 shrink-0 items-center justify-center rounded-[20px] bg-lime text-navy">
              <Pill size={32} strokeWidth={2} aria-hidden="true" />
            </div>
            <div className="min-w-0">
              {med ? (
                <>
                  {/* Latin names stay LTR (bdi) but line up with the page's reading side. */}
                  <h1 className="font-display text-[26px] leading-tight font-extrabold break-words">
                    <bdi dir="ltr">{med.name}</bdi>
                  </h1>
                  {subtitle && (
                    <p className="text-[13px] text-on-navy">
                      <bdi dir="ltr">{subtitle}</bdi>
                    </p>
                  )}
                  {med.holder && <HolderLine holder={med.holder} className="mt-1 text-on-navy" />}
                  {med.source === 'pharmacy' && <NotInRegistryBadge className="mt-2" />}
                </>
              ) : medicine.state === 'error' ? (
                <h1 className="font-display text-xl font-extrabold">{t.medicine.loadError}</h1>
              ) : (
                <p className="h-8 w-40 animate-pulse rounded-control bg-white/15" aria-label={t.common.loading} />
              )}
            </div>
          </div>
        </HeroHeader>

        <Card elevated className="relative z-10 mx-4 -mt-16 flex items-center gap-3.5">
          <div className="font-display text-[40px] leading-none font-extrabold text-teal-dark">
            {rows ? (
              <Num value={rows.length} />
            ) : availability.state === 'error' ? (
              <span aria-hidden="true">–</span>
            ) : (
              <LoaderCircle size={32} className="animate-spin" aria-label={t.common.loading} />
            )}
          </div>
          <div className="min-w-0 flex-1">
            <p className="text-[15px] font-semibold">
              {rows ? <Plural n={rows.length} forms={t.medicine.count} /> : availability.state === 'error' ? t.medicine.count.other : t.common.loading}
            </p>
            <p className="mt-0.5 text-xs text-slate">
              {cachedAt ? <Template text={t.offline.savedInfo} values={{ ago: <Ago at={cachedAt} /> }} /> : t.medicine.live}
            </p>
          </div>
          <Link
            to={mapPath(medicineId)}
            className="inline-flex h-11 shrink-0 items-center gap-1.5 rounded-control bg-teal-soft px-3 text-[13px] font-semibold text-teal-dark hover:brightness-95 focus-visible:outline-2 focus-visible:outline-teal"
          >
            <MapIcon size={16} strokeWidth={2} aria-hidden="true" />
            {t.medicine.map}
          </Link>
        </Card>

        {med && med.source === 'pharmacy' && (
          <Card className="mx-4 mt-2.5 flex items-center gap-3">
            <Store size={22} aria-hidden="true" className="shrink-0 text-warn-ink" />
            <p className="min-w-0 text-sm">{t.medicine.pharmacyAdded}</p>
          </Card>
        )}

        {med && med.source !== 'pharmacy' && med.official_price !== null && (
          <Card className="mx-4 mt-2.5 flex items-center gap-3">
            <BadgeCheck size={22} aria-hidden="true" className="shrink-0 text-teal-dark" />
            <div className="min-w-0">
              <p className="text-[15px]">
                {t.medicine.officialPrice}{' '}
                <strong className="font-bold">
                  <Price value={med.official_price} />
                </strong>
              </p>
              <p className="mt-0.5 text-xs text-slate">
                {med.price_date ? <Template text={t.medicine.registryOf} values={{ date: <MonthText day={med.price_date} /> }} /> : t.medicine.registry}
                {med.registry_status === 'out' && ` · ${t.medicine.registryOut}`}
              </p>
            </div>
          </Card>
        )}

        <div className="flex flex-col gap-2.5 px-4 pt-5">
          {availability.state === 'error' && (
            <p role="alert" className={`rounded-card bg-white p-4 text-sm font-medium ${offline ? 'text-navy' : 'text-danger'}`}>
              {offline ? t.offline.noSaved : t.medicine.loadError}
            </p>
          )}
          {rows && rows.length === 0 && <EmptyState />}
          {rows && rows.length > 0 && (
            <>
              <LocationNote geo={geo} onRetry={retry} note={t.medicine.sortedByName} />
              <ul className="flex flex-col gap-2.5" aria-live="polite">
                {rows.map((r, i) => (
                  <li key={r.pharmacy.id}>
                    <PharmacyResult row={r} nearest={hasNearest && i === 0} medicineId={medicineId} medicine={med} onReserve={setReserveTarget} offline={offline} />
                  </li>
                ))}
              </ul>
            </>
          )}
        </div>
      </main>

      {target && (target.phone || directions) && (
        <div className="fixed inset-x-0 bottom-0 z-30">
          <div className="mx-auto flex max-w-[480px] items-center gap-2.5 rounded-t-[28px] bg-white px-4 pt-3.5 pb-[calc(18px+env(safe-area-inset-bottom))] shadow-sheet">
            {offline && target.phone ? (
              <>
                <ButtonLink href={telUrl(target.phone)} size="lg" variant="dark" icon={PhoneIcon} className="min-w-0 flex-1">
                  <span className="truncate">{t.offline.callName.replace('{name}', target.name)}</span>
                </ButtonLink>
                {directions && (
                  <a
                    href={directions}
                    target="_blank"
                    rel="noreferrer"
                    aria-label={t.medicine.directionsTo.replace('{name}', target.name)}
                    title={t.medicine.directionsTo.replace('{name}', target.name)}
                    className="flex size-14 shrink-0 items-center justify-center rounded-button bg-mist text-navy hover:bg-edge focus-visible:outline-2 focus-visible:outline-teal"
                  >
                    <Navigation size={22} strokeWidth={2} aria-hidden="true" />
                  </a>
                )}
              </>
            ) : (
              <>
            {target.phone && (
              <a
                href={telUrl(target.phone)}
                aria-label={t.medicine.callName.replace('{name}', target.name)}
                title={t.medicine.callName.replace('{name}', target.name)}
                className="flex size-14 shrink-0 items-center justify-center rounded-button bg-mist text-navy hover:bg-edge focus-visible:outline-2 focus-visible:outline-teal"
              >
                <PhoneIcon size={22} strokeWidth={2} aria-hidden="true" />
              </a>
            )}
            {directions && (
              <ButtonLink href={directions} target="_blank" rel="noreferrer" size="lg" icon={Navigation} className="min-w-0 flex-1">
                <span className="truncate">{t.medicine.directionsTo.replace('{name}', target.name)}</span>
              </ButtonLink>
            )}
              </>
            )}
          </div>
        </div>
      )}

      <ReserveSheet target={reserveTarget} onClose={() => setReserveTarget(null)} />
    </div>
  )
}
