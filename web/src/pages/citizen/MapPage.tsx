import { ChevronLeft, ChevronRight, LoaderCircle, LocateFixed, Moon, Navigation, Phone as PhoneIcon, Pill, Sun, X } from 'lucide-react'
import { useCallback, useMemo, useState, useSyncExternalStore, type CSSProperties, type ReactNode } from 'react'
import { Link, useSearchParams } from 'react-router'
import { DistanceTile } from '../../citizen/home/DistanceTile'
import { MapSearch } from '../../citizen/map/MapSearch'
import { QuartierFilter } from '../../citizen/QuartierFilter'
import { PharmacyMap, type MapInsets, type MapPoint } from '../../components/map/PharmacyMap'
import { Num } from '../../components/Numbers'
import { Template } from '../../components/Template'
import { Tag } from '../../components/ui/Chip'
import { DragSheet, type Snap } from '../../components/ui/DragSheet'
import { VerifiedBadge } from '../../components/ui/VerifiedBadge'
import { StatusBadge } from '../../components/ui/StatusBadge'
import { getMedicine, getMedicineStockLevels, subscribeMedicineAvailability, type Pharmacy, type StockLevel } from '../../data'
import { useGeolocation } from '../../hooks/useGeolocation'
import { useLivePharmacies } from '../../hooks/useLivePharmacies'
import { useLiveQuery } from '../../hooks/useLiveQuery'
import { useMapNight } from '../../hooks/useMapNight'
import { matchesPlaceAndDuty, usePharmacyFilters } from '../../hooks/usePharmacyFilters'
import { useBack } from '../../hooks/useBack'
import { useI18n } from '../../i18n/context'
import { distanceMeters, NOUAKCHOTT, type LatLng } from '../../lib/geo'
import { directionsUrl, telUrl } from '../../lib/links'
import { isQuartier } from '../../lib/quartiers'

const DESKTOP = '(min-width: 768px)'
const PANEL_WIDTH = 400
const TOP_INSET = 116 // search + chips
/** Farther than this from Nouakchott, the first view shows the pharmacies, not the person. */
const CITY_RADIUS_M = 40_000
const FIRST_VIEW = 4 // nearest pharmacies shown around the person at first

function useIsDesktop(): boolean {
  return useSyncExternalStore(
    (onChange) => {
      const mq = window.matchMedia(DESKTOP)
      mq.addEventListener('change', onChange)
      return () => mq.removeEventListener('change', onChange)
    },
    () => window.matchMedia(DESKTOP).matches,
  )
}

/** Live height of the element given this ref (0 before it is there). */
function useHeight(): [(el: HTMLElement | null) => (() => void) | undefined, number] {
  const [height, setHeight] = useState(0)
  const ref = useCallback((el: HTMLElement | null) => {
    if (!el) return undefined
    const observer = new ResizeObserver(() => setHeight(el.offsetHeight))
    observer.observe(el)
    return () => observer.disconnect()
  }, [])
  return [ref, height]
}

type Row = { pharmacy: Pharmacy; open: boolean; onDuty: boolean; distance: number | null; level: StockLevel | null }

function RowStatus({ row }: { row: Row }) {
  const { t } = useI18n()
  const { pharmacy } = row
  return (
    <div className="mt-1 flex flex-wrap items-center gap-x-2.5 gap-y-1 text-xs text-(--map-muted)">
      <StatusBadge status={row.open ? 'open' : 'closed'} variant="inline" detail={row.open && row.onDuty ? t.home.onDuty : undefined} />
      {pharmacy.verified && <VerifiedBadge />}
      {row.level && <StatusBadge status={row.level} variant="inline" />}
      {isQuartier(pharmacy.quartier) && <span>{t.quartiers[pharmacy.quartier]}</span>}
      {pharmacy.is_demo && <Tag className="!py-0.5 text-[11px] !text-(--map-ink)">{t.citizen.demoBadge}</Tag>}
    </div>
  )
}

/** The nearest (or chosen) pharmacy: card, call and directions. */
function Featured({ row, medicineId }: { row: Row; medicineId: string | null }) {
  const { t } = useI18n()
  const { pharmacy: p } = row
  const directions = directionsUrl(p)
  return (
    <>
      <div className="relative flex items-center gap-3 rounded-card border-2 border-teal p-3 focus-within:outline-2 focus-within:outline-teal">
        <DistanceTile meters={row.distance} highlight />
        <div className="min-w-0 flex-1">
          <Link
            to={`/p/${p.id}${medicineId ? `?m=${medicineId}` : ''}`}
            aria-label={t.map.details.replace('{name}', p.name)}
            className="block truncate text-[15px] font-semibold outline-none after:absolute after:inset-0 after:content-['']"
          >
            <bdi>{p.name}</bdi>
          </Link>
          <RowStatus row={row} />
        </div>
      </div>
      <div className="mt-3 flex gap-2.5">
        {p.phone && (
          <a
            href={telUrl(p.phone)}
            aria-label={t.map.call.replace('{name}', p.name)}
            title={t.map.call.replace('{name}', p.name)}
            className="flex size-13.5 shrink-0 items-center justify-center rounded-button bg-(--map-soft) focus-visible:outline-2 focus-visible:outline-teal"
          >
            <PhoneIcon size={22} aria-hidden="true" />
          </a>
        )}
        {directions && (
          <a
            href={directions}
            target="_blank"
            rel="noreferrer"
            className="flex h-13.5 min-w-0 flex-1 items-center justify-center gap-2 rounded-button bg-lime font-display text-base font-extrabold text-[#0b2e59] hover:brightness-95 focus-visible:outline-3 focus-visible:outline-offset-2 focus-visible:outline-teal"
          >
            <Navigation size={20} strokeWidth={2.2} aria-hidden="true" />
            {t.map.directions}
          </a>
        )}
      </div>
    </>
  )
}

function FilterChip({ selected, onClick, children }: { selected: boolean; onClick: () => void; children: ReactNode }) {
  return (
    <button
      type="button"
      aria-pressed={selected}
      onClick={onClick}
      className={`relative inline-flex h-9 shrink-0 items-center gap-1.5 rounded-full px-3.5 text-[13px] font-semibold whitespace-nowrap shadow-[0_6px_14px_rgba(6,24,47,.18)] before:absolute before:inset-x-0 before:-inset-y-1 before:content-[''] focus-visible:outline-3 focus-visible:outline-offset-2 focus-visible:outline-teal ${
        selected ? 'bg-lime font-bold text-[#0b2e59]' : 'bg-(--map-panel) text-(--map-ink)'
      }`}
    >
      {children}
    </button>
  )
}

const ROUND =
  'flex size-12.5 shrink-0 items-center justify-center rounded-2xl bg-(--map-panel) text-(--map-ink) shadow-[0_8px_20px_rgba(6,24,47,.2)] focus-visible:outline-3 focus-visible:outline-offset-2 focus-visible:outline-teal'

/**
 * /map — pharmacies on the map, live (design/mockups/Map.dc.html and MapNight.dc.html).
 * ?m=<medicine id>: only the pharmacies that have it. Other filters: hooks/usePharmacyFilters.ts.
 */
export function MapPage() {
  const { t, dir } = useI18n()
  const isDesktop = useIsDesktop()
  const { night, toggle } = useMapNight()
  const [params, setParams] = useSearchParams()
  const medicineId = params.get('m')
  const goBack = useBack(medicineId ? `/m/${medicineId}` : '/')

  const { pharmacies, statuses, error } = useLivePharmacies()
  const filters = usePharmacyFilters(pharmacies, statuses)
  const { quartier, onDuty: dutyOnly } = filters
  const showClosed = !filters.openOnly
  const stock = useLiveQuery(
    medicineId,
    () => getMedicineStockLevels(medicineId ?? ''),
    (cb) => subscribeMedicineAvailability(medicineId ?? '', cb),
  )
  // By id: the general search leaves out unverified medicines.
  const searched = useLiveQuery(medicineId, () => getMedicine(medicineId ?? ''))
  const levels = stock.state === 'ok' ? stock.data : null
  const { geo, retry } = useGeolocation()
  const user: LatLng | null = geo.state === 'ok' ? geo.pos : null

  const [chosenId, setChosenId] = useState<string | null>(null)
  const [recenter, setRecenter] = useState(0)
  const [snap, setSnap] = useState<Snap>('peek')
  const [pageRef, pageHeight] = useHeight()
  const [headRef, headHeight] = useHeight()

  const setFilter: typeof filters.set = (changes) => {
    setChosenId(null)
    filters.set(changes)
  }
  const setMedicine = (id: string | null) => {
    setChosenId(null)
    setParams(
      (prev) => {
        if (id) prev.set('m', id)
        else prev.delete('m')
        return prev
      },
      { replace: true },
    )
  }

  // ---------------------------------------------------------------- rows
  /** Every pharmacy (with the medicine, if one is chosen), nearest first or open first. */
  const candidates: Row[] | null = useMemo(() => {
    if (!pharmacies || (medicineId && !levels)) return null
    return pharmacies
      .filter((p) => !medicineId || levels?.has(p.id))
      .map((p) => ({
        pharmacy: p,
        open: statuses.get(p.id)?.is_open ?? false,
        onDuty: statuses.get(p.id)?.on_duty_today ?? false,
        distance: user && p.lat != null && p.lng != null ? distanceMeters(user, { lat: p.lat, lng: p.lng }) : null,
        level: levels?.get(p.id) ?? null,
      }))
      .sort((a, b) =>
        user
          ? (a.distance ?? Infinity) - (b.distance ?? Infinity)
          : Number(b.open) - Number(a.open) || a.pharmacy.name.localeCompare(b.pharmacy.name),
      )
  }, [pharmacies, statuses, medicineId, levels, user])

  const matching = candidates?.filter((r) => matchesPlaceAndDuty({ quartier, onDuty: dutyOnly }, r.pharmacy, r.onDuty)) ?? null
  const openCount = matching?.filter((r) => r.open).length ?? null
  // A pharmacy found by the search stays visible even if it is closed or outside the filters.
  const rows = candidates?.filter((r) => r.pharmacy.id === chosenId || (matching?.includes(r) && (showClosed || r.open))) ?? null
  const nearest = user ? (matching?.find((r) => r.open && r.distance !== null) ?? null) : null
  const chosen = rows?.find((r) => r.pharmacy.id === chosenId) ?? null
  const featured = chosen ?? nearest ?? rows?.[0] ?? null
  const others = rows?.filter((r) => r !== featured) ?? []

  const points: MapPoint[] = (rows ?? []).flatMap((r) => {
    const { id, name, lat, lng } = r.pharmacy
    if (lat == null || lng == null) return []
    const word = t.ui.status[r.open ? 'open' : 'closed']
    return [{ id, lat, lng, kind: r === nearest ? 'nearest' : r.open ? 'open' : 'closed', label: `${name} · ${word}` }]
  })
  const userInCity = user !== null && distanceMeters(user, NOUAKCHOTT) < CITY_RADIUS_M
  // A moughataa was chosen: show it, wherever the person is.
  const fit: LatLng[] = userInCity && !quartier && points.length > 0 ? [user, ...points.slice(0, FIRST_VIEW)] : points

  // ---------------------------------------------------------------- layout
  const peek = Math.max(headHeight + 28, 120)
  const heights: Record<Snap, number> = {
    peek: Math.min(peek, Math.max(pageHeight - 180, 120)),
    half: Math.max(peek, Math.round(pageHeight * 0.6)),
    full: Math.max(peek, pageHeight - TOP_INSET - 12),
  }
  const ready = rows !== null && pageHeight > 0 && headHeight > 0
  const insets: MapInsets = isDesktop
    ? { top: 0, bottom: 0, left: dir === 'rtl' ? 0 : PANEL_WIDTH + 16, right: dir === 'rtl' ? PANEL_WIDTH + 16 : 0 }
    : { top: TOP_INSET, bottom: heights.peek, left: 40, right: 0 } // left: the round buttons

  const choose = (id: string) => {
    setChosenId(id)
    setSnap('peek')
  }
  const locate = () => {
    if (user) setRecenter((n) => n + 1)
    else retry()
  }

  const medicine = searched.state === 'ok' ? searched.data : null
  const Back = dir === 'rtl' ? ChevronRight : ChevronLeft

  // ---------------------------------------------------------------- pieces
  const failed = error || stock.state === 'error'
  let head: ReactNode
  if (failed && !rows) head = <p className="pb-3 text-sm font-semibold text-danger">{t.citizen.loadError}</p>
  else if (!rows) {
    head = (
      <p role="status" className="flex items-center gap-2 pb-3 text-sm text-(--map-muted)">
        <LoaderCircle size={16} className="animate-spin" aria-hidden="true" />
        {t.common.loading}
      </p>
    )
  } else if (!featured) {
    const nowhere = candidates?.length === 0
    const filtered = quartier !== null || dutyOnly
    head = (
      <div className="flex flex-col items-start gap-1 pb-3">
        <p className="text-[15px] font-semibold">
          {!nowhere && filtered ? (
            showClosed || matching?.length === 0 ? (
              t.citizen.filters.none
            ) : (
              t.citizen.filters.noneOpen
            )
          ) : !nowhere ? (
            medicineId ? (
              t.citizen.empty.noOpenWithMedicine
            ) : (
              t.citizen.empty.noOpen
            )
          ) : medicine ? (
            <Template text={t.citizen.empty.noMedicine} values={{ medicine: <bdi dir="ltr">{medicine.name}</bdi> }} />
          ) : (
            t.citizen.empty.noPharmacies
          )}
        </p>
        <div className="flex flex-wrap gap-x-4">
          {!nowhere && filtered && (
            <button type="button" onClick={() => setFilter({ q: null, duty: null })} className="min-h-11 text-sm font-semibold text-teal-dark underline underline-offset-2">
              {t.citizen.filters.clear}
            </button>
          )}
          {!nowhere && !showClosed && matching && matching.length > 0 && (
            <button type="button" onClick={() => setFilter({ all: '1' })} className="min-h-11 text-sm font-semibold text-teal-dark underline underline-offset-2">
              {medicineId || filtered ? t.citizen.empty.showClosedToo : t.citizen.empty.showAll}
            </button>
          )}
        </div>
      </div>
    )
  } else {
    head = (
      <div className="pb-3">
        <div className="mb-2.5 flex min-h-8 items-center justify-between gap-3">
          <h1 className="font-display text-[19px] font-extrabold">
            {chosen ? t.map.selected : nearest ? t.map.nearest : featured.open ? t.map.openList : t.map.pharmacies}
          </h1>
          {chosen ? (
            <button
              type="button"
              onClick={() => setChosenId(null)}
              aria-label={t.map.unselect}
              title={t.map.unselect}
              className="-my-2 flex size-11 items-center justify-center rounded-control focus-visible:outline-2 focus-visible:outline-teal"
            >
              <X size={20} aria-hidden="true" />
            </button>
          ) : (
            !isDesktop && others.length > 0 && <span className="text-xs text-(--map-muted)">{t.map.drag}</span>
          )}
        </div>
        <Featured row={featured} medicineId={medicineId} />
      </div>
    )
  }

  const list = others.length > 0 && (
    <>
      <h2 className="pt-2 pb-2 font-display text-base font-extrabold">{t.map.others}</h2>
      <ul className="flex flex-col gap-2">
        {others.map((r) => (
          <li key={r.pharmacy.id}>
            <button
              type="button"
              onClick={() => choose(r.pharmacy.id)}
              className="flex w-full items-center gap-3 rounded-card bg-(--map-soft) p-2.5 text-start hover:ring-2 hover:ring-teal focus-visible:outline-2 focus-visible:outline-teal"
            >
              <DistanceTile meters={r.distance} highlight={false} />
              <span className="min-w-0 flex-1">
                <span className="block truncate text-[15px] font-semibold">
                  <bdi>{r.pharmacy.name}</bdi>
                </span>
                <RowStatus row={r} />
              </span>
            </button>
          </li>
        ))}
      </ul>
    </>
  )

  const locationHint = geo.state === 'denied' || geo.state === 'unavailable' ? <p className="pb-2 text-xs text-(--map-muted)">{geo.state === 'denied' ? t.home.locationBlocked : t.home.noLocation}</p> : null

  const top = (
    <div className={`flex flex-col gap-2.5 ${isDesktop ? '' : 'absolute inset-x-4 top-4 z-30'}`}>
      <div className="relative z-10 flex gap-2">
        <button type="button" onClick={goBack} aria-label={t.map.back} title={t.map.back} className={ROUND}>
          <Back size={20} strokeWidth={2.2} aria-hidden="true" />
        </button>
        <MapSearch pharmacies={pharmacies ?? []} onPharmacy={choose} onMedicine={setMedicine} />
      </div>
      <div role="group" aria-label={t.citizen.filtersLabel} className="scrollbar-none -mx-4 flex gap-2 overflow-x-auto px-4 py-1">
        {medicineId && (
          <button
            type="button"
            onClick={() => setMedicine(null)}
            aria-label={t.map.clearMedicine.replace('{name}', medicine?.name ?? '')}
            className="inline-flex h-9 max-w-48 shrink-0 items-center gap-1.5 rounded-full bg-teal px-3 text-[13px] font-bold text-[#06182f] shadow-[0_6px_14px_rgba(6,24,47,.18)] focus-visible:outline-3 focus-visible:outline-offset-2 focus-visible:outline-teal"
          >
            <Pill size={15} aria-hidden="true" className="shrink-0" />
            <bdi className="truncate">{medicine?.name ?? '…'}</bdi>
            <X size={15} aria-hidden="true" className="shrink-0" />
          </button>
        )}
        <FilterChip selected={!showClosed} onClick={() => setFilter({ all: null })}>
          <span aria-hidden="true" className={`size-2 rounded-full ${showClosed ? 'bg-teal' : 'bg-[#0b2e59]'}`} />
          <span>
            <Template text={t.map.openNow} values={{ n: openCount === null ? '…' : <Num value={openCount} /> }} />
          </span>
        </FilterChip>
        <FilterChip selected={showClosed} onClick={() => setFilter({ all: '1' })}>
          {t.map.all}
        </FilterChip>
        <QuartierFilter
          value={quartier}
          options={filters.quartiers}
          onChange={(value) => setFilter({ q: value })}
          className={`shadow-[0_6px_14px_rgba(6,24,47,.18)] ${quartier ? 'bg-lime font-bold text-[#0b2e59]' : 'bg-(--map-panel) text-(--map-ink)'}`}
        />
        {filters.hasDuty && (
          <FilterChip selected={dutyOnly} onClick={() => setFilter({ duty: dutyOnly ? null : '1' })}>
            {t.citizen.filters.onDuty}
          </FilterChip>
        )}
      </div>
    </div>
  )

  const NightIcon = night ? Sun : Moon
  const tools = (
    <div
      className="absolute z-10 flex flex-col gap-2.5"
      style={isDesktop ? { left: dir === 'rtl' ? 16 : undefined, right: dir === 'rtl' ? undefined : 16, top: 16 } : { left: 16, bottom: heights.peek + 44 }}
    >
      <button type="button" onClick={toggle} aria-label={night ? t.map.toDay : t.map.toNight} title={night ? t.map.toDay : t.map.toNight} className={ROUND}>
        <NightIcon size={20} strokeWidth={2.2} aria-hidden="true" />
      </button>
      <button type="button" onClick={locate} aria-label={t.map.locate} title={t.map.locate} className={`${ROUND} !text-[#2f7cf6]`}>
        {geo.state === 'locating' ? <LoaderCircle size={22} className="animate-spin" aria-hidden="true" /> : <LocateFixed size={22} strokeWidth={2.2} aria-hidden="true" />}
      </button>
    </div>
  )

  return (
    <main
      ref={pageRef}
      className={`map-page relative h-dvh overflow-hidden bg-(--map-land) font-ui ${night ? 'map-night' : 'map-day'}`}
      style={{ '--map-bottom': isDesktop ? '0px' : `${heights.peek}px` } as CSSProperties}
    >
      <PharmacyMap
        points={points}
        fit={fit}
        fitKey={ready ? `${medicineId}|${showClosed}|${quartier}|${dutyOnly}|${isDesktop}|${geo.state === 'ok'}` : ''}
        selectedId={chosen?.pharmacy.id ?? null}
        onSelect={choose}
        user={user}
        recenter={recenter}
        insets={insets}
        night={night}
        label={t.citizen.mapLabel}
      />
      {tools}
      {isDesktop ? (
        <section
          aria-label={t.citizen.listLabel}
          className="absolute inset-y-4 start-4 z-20 flex flex-col overflow-hidden rounded-hero bg-(--map-panel) text-(--map-ink) shadow-float"
          style={{ width: PANEL_WIDTH }}
        >
          {/* On the panel itself, the search and chips need another shade than the panel. */}
          <div className="relative z-10 p-4 pb-2" style={{ '--map-panel': 'var(--map-soft)' } as CSSProperties}>
            {top}
          </div>
          <div className="min-h-0 flex-1 overflow-y-auto px-4 pb-4">
            <div ref={headRef}>{head}</div>
            {locationHint}
            {list}
          </div>
        </section>
      ) : (
        <>
          {top}
          <DragSheet snap={snap} onSnap={setSnap} heights={heights} label={t.citizen.listLabel} handleLabel={t.citizen.resizeList} header={<div ref={headRef}>{head}</div>}>
            {locationHint}
            {list}
          </DragSheet>
        </>
      )}
    </main>
  )
}
