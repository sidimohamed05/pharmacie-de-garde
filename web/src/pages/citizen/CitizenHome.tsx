import { CircleCheck, LoaderCircle, LocateFixed, Moon, type LucideIcon } from 'lucide-react'
import { useEffect, useLayoutEffect, useMemo, useRef, useState, useSyncExternalStore, type ReactNode } from 'react'
import { useSearchParams } from 'react-router'
import { BottomSheet, type Snap } from '../../citizen/BottomSheet'
import { CitizenMap, type MapPoint } from '../../citizen/CitizenMap'
import { medicineLabel, useAvailability, useCatalog, usePharmacies, type Medicine, type Pharmacy } from '../../citizen/data'
import { MedicineSearch } from '../../citizen/MedicineSearch'
import { PharmacyCard } from '../../citizen/PharmacyCard'
import { Plural, Template } from '../../components/Template'
import { useI18n } from '../../i18n/context'
import { distanceMeters, type LatLng } from '../../lib/geo'

const DESKTOP_QUERY = '(min-width: 768px)'
const PEEK = 92 // px of the bottom sheet always visible on mobile

function useIsDesktop(): boolean {
  return useSyncExternalStore(
    (onChange) => {
      const mq = window.matchMedia(DESKTOP_QUERY)
      mq.addEventListener('change', onChange)
      return () => mq.removeEventListener('change', onChange)
    },
    () => window.matchMedia(DESKTOP_QUERY).matches,
  )
}

/** Live height of an element; `mounted` re-attaches when the element is swapped (layout change). */
function useElementHeight<T extends HTMLElement>(mounted: unknown) {
  const ref = useRef<T>(null)
  const [height, setHeight] = useState(0)
  useLayoutEffect(() => {
    const el = ref.current
    if (!el) return
    const observer = new ResizeObserver(([entry]) => setHeight(entry.contentRect.height))
    observer.observe(el)
    return () => observer.disconnect()
  }, [mounted])
  return [ref, height] as const
}

function scrollToCard(id: string) {
  window.requestAnimationFrame(() =>
    document.getElementById(`pharmacy-${id}`)?.scrollIntoView({ block: 'nearest', behavior: 'smooth' }),
  )
}

/** Sheet heights for a container of the given height (px). */
function sheetHeights(container: number, peek: number): Record<Snap, number> {
  return {
    peek,
    half: Math.max(peek, Math.round(container * 0.5)),
    full: Math.max(peek, container - 72),
  }
}

type Located = { state: 'idle' } | { state: 'locating' } | { state: 'ok'; pos: LatLng } | { state: 'error' }

function Chip({
  pressed,
  onClick,
  icon: Icon,
  children,
  busy,
}: {
  pressed: boolean
  onClick: () => void
  icon: LucideIcon
  children: ReactNode
  busy?: boolean
}) {
  return (
    <button
      type="button"
      aria-pressed={pressed}
      onClick={onClick}
      className={`inline-flex h-9 shrink-0 items-center gap-1.5 rounded-md border px-3 text-sm font-medium ${
        pressed ? 'border-accent bg-accent-soft text-fg' : 'border-line bg-surface text-fg hover:border-accent'
      }`}
    >
      {busy ? (
        <LoaderCircle size={16} aria-hidden="true" className="text-primary motion-safe:animate-spin" />
      ) : (
        <Icon size={16} aria-hidden="true" className="text-primary" />
      )}
      {children}
    </button>
  )
}

type Row = { pharmacy: Pharmacy; distance: number | null }

export function CitizenHome() {
  const { t } = useI18n()
  const isDesktop = useIsDesktop()
  const [params, setParams] = useSearchParams()
  const medicineId = params.get('m')

  const catalog = useCatalog()
  const { data, error } = usePharmacies()
  const availability = useAvailability(medicineId)

  // ?open=1 (from the v2 home) starts with « open now » on.
  const [openOnly, setOpenOnly] = useState(() => params.get('open') === '1')
  const [onDutyOnly, setOnDutyOnly] = useState(false)
  const [selectedId, setSelectedId] = useState<string | null>(null)
  const [located, setLocated] = useState<Located>({ state: 'idle' })
  const [snap, setSnap] = useState<Snap>('peek')
  const [containerRef, containerHeight] = useElementHeight<HTMLElement>(isDesktop)

  const medicine: Medicine | null = useMemo(() => catalog.find((m) => m.id === medicineId) ?? null, [catalog, medicineId])
  const medicineText = medicine ? medicineLabel(medicine) : null
  const userPos = located.state === 'ok' ? located.pos : null

  const selectMedicine = (m: Medicine | null) => {
    setSelectedId(null)
    setParams(m ? { m: m.id } : {}, { replace: true })
  }

  const locate = () => {
    if (!('geolocation' in navigator)) {
      setLocated({ state: 'error' })
      return
    }
    setLocated({ state: 'locating' })
    navigator.geolocation.getCurrentPosition(
      (p) => setLocated({ state: 'ok', pos: { lat: p.coords.latitude, lng: p.coords.longitude } }),
      () => setLocated({ state: 'error' }),
      { enableHighAccuracy: true, timeout: 10000, maximumAge: 60000 },
    )
  }

  // ---------------------------------------------------------------- results
  const statuses = data?.statuses
  const withMedicine: Pharmacy[] | null = useMemo(() => {
    if (!data) return null
    if (!medicineId) return data.pharmacies
    if (!availability) return null
    return data.pharmacies.filter((p) => availability.get(p.id) === true)
  }, [data, medicineId, availability])

  const rows: Row[] | null = useMemo(() => {
    if (!withMedicine) return null
    const list = withMedicine
      .filter((p) => !openOnly || statuses?.get(p.id)?.is_open)
      .filter((p) => !onDutyOnly || statuses?.get(p.id)?.on_duty_today)
      .map((p) => ({
        pharmacy: p,
        distance: userPos && p.lat != null && p.lng != null ? distanceMeters(userPos, { lat: p.lat, lng: p.lng }) : null,
      }))
    return list.sort((a, b) => {
      // Near me: by distance. Otherwise: open first, then by name.
      if (userPos) return (a.distance ?? Infinity) - (b.distance ?? Infinity)
      const open = Number(statuses?.get(b.pharmacy.id)?.is_open ?? false) - Number(statuses?.get(a.pharmacy.id)?.is_open ?? false)
      return open || a.pharmacy.name.localeCompare(b.pharmacy.name)
    })
  }, [withMedicine, openOnly, onDutyOnly, statuses, userPos])

  const points: MapPoint[] = useMemo(
    () =>
      (rows ?? [])
        .filter((r) => r.pharmacy.lat != null && r.pharmacy.lng != null)
        .map((r) => ({
          id: r.pharmacy.id,
          name: r.pharmacy.name,
          lat: r.pharmacy.lat!,
          lng: r.pharmacy.lng!,
          open: statuses?.get(r.pharmacy.id)?.is_open ?? false,
        })),
    [rows, statuses],
  )
  const fitKey = `${medicineId ?? ''}|${openOnly}|${onDutyOnly}|${rows ? 'ready' : 'loading'}`

  // A selected pharmacy that left the results is no longer selected.
  const selectedVisible = selectedId !== null && (rows ?? []).some((r) => r.pharmacy.id === selectedId)
  const activeSelection = selectedVisible ? selectedId : null

  const selectFromMap = (id: string) => {
    setSelectedId(id)
    if (!isDesktop && snap === 'peek') setSnap('half')
    scrollToCard(id)
  }
  const selectFromList = (id: string) => {
    setSelectedId(id)
    if (!isDesktop && snap === 'full') setSnap('half')
  }

  useEffect(() => {
    if (activeSelection) scrollToCard(activeSelection)
  }, [snap, activeSelection])

  const heights = sheetHeights(containerHeight, PEEK)
  const bottomInset = isDesktop ? 0 : Math.max(0, heights[snap] - PEEK)

  // ---------------------------------------------------------------- pieces
  const showAll = () => {
    setOpenOnly(false)
    setOnDutyOnly(false)
  }

  let body: ReactNode
  if (error) {
    body = <p className="py-4 text-sm text-closed">{t.citizen.loadError}</p>
  } else if (!rows) {
    body = (
      <p className="inline-flex items-center gap-2 py-4 text-sm text-fg-muted">
        <LoaderCircle size={16} aria-hidden="true" className="motion-safe:animate-spin" />
        {t.common.loading}
      </p>
    )
  } else if (rows.length === 0) {
    let text: ReactNode
    let action: ReactNode = null
    const showAllButton = (label: string) => (
      <button type="button" onClick={showAll} className="text-sm font-medium text-primary underline underline-offset-2">
        {label}
      </button>
    )
    if (data && data.pharmacies.length === 0) text = t.citizen.empty.noPharmacies
    else if (medicineText && withMedicine && withMedicine.length === 0)
      text = <Template text={t.citizen.empty.noMedicine} values={{ medicine: <bdi dir="ltr">{medicineText}</bdi> }} />
    else if (medicineText && openOnly) {
      text = t.citizen.empty.noOpenWithMedicine
      action = showAllButton(t.citizen.empty.showClosedToo)
    } else if (openOnly) {
      text = t.citizen.empty.noOpen
      action = showAllButton(t.citizen.empty.showAll)
    } else {
      text = t.citizen.empty.noOnDuty
      action = showAllButton(t.citizen.empty.showAll)
    }
    body = (
      <div className="flex flex-col items-start gap-2 py-4">
        <p className="text-fg">{text}</p>
        {action}
      </div>
    )
  } else {
    body = (
      <ul className="flex flex-col gap-3">
        {rows.map((r) => (
          <li key={r.pharmacy.id}>
            <PharmacyCard
              pharmacy={r.pharmacy}
              status={statuses?.get(r.pharmacy.id)}
              distance={r.distance}
              medicine={medicineText}
              medicineId={medicineId}
              selected={r.pharmacy.id === activeSelection}
              onSelect={() => selectFromList(r.pharmacy.id)}
            />
          </li>
        ))}
      </ul>
    )
  }

  const summary = (
    <div className="flex flex-col">
      <p className="font-semibold">
        {rows ? <Plural n={rows.length} forms={t.citizen.resultCount} /> : t.common.loading}
      </p>
      <p className="truncate text-sm text-fg-muted">
        {medicineText ? (
          <Template text={t.citizen.withMedicine} values={{ medicine: <bdi dir="ltr">{medicineText}</bdi> }} />
        ) : userPos ? (
          t.citizen.sortedByDistance
        ) : (
          t.citizen.allPharmacies
        )}
      </p>
    </div>
  )

  const controls = (
    <>
      <MedicineSearch catalog={catalog} selected={medicine} onSelect={selectMedicine} />
      <div role="group" aria-label={t.citizen.filtersLabel} className="flex gap-2 overflow-x-auto [scrollbar-width:none] [&::-webkit-scrollbar]:hidden">
        <Chip pressed={openOnly} onClick={() => setOpenOnly((v) => !v)} icon={CircleCheck}>
          {t.citizen.openNow}
        </Chip>
        <Chip pressed={onDutyOnly} onClick={() => setOnDutyOnly((v) => !v)} icon={Moon}>
          {t.citizen.onDutyTonight}
        </Chip>
        <Chip pressed={located.state === 'ok'} onClick={locate} icon={LocateFixed} busy={located.state === 'locating'}>
          {t.citizen.nearMe}
        </Chip>
      </div>
      {located.state === 'error' && (
        <p role="status" className="rounded-md border border-line bg-surface px-3 py-2 text-sm text-fg-muted">
          {t.citizen.locationError}
        </p>
      )}
    </>
  )

  const map = (
    <CitizenMap
      points={points}
      selectedId={activeSelection}
      onSelect={selectFromMap}
      user={userPos}
      fitKey={fitKey}
      bottomInset={bottomInset}
      label={t.citizen.mapLabel}
    />
  )

  if (isDesktop) {
    return (
      <main className="flex h-[calc(100dvh-3.5rem-1px)]">
        <aside aria-label={t.citizen.listLabel} className="flex w-[400px] shrink-0 flex-col border-e border-line bg-bg">
          <div className="flex flex-col gap-3 border-b border-line p-4">
            <h1 className="text-lg font-semibold">{t.citizen.title}</h1>
            {controls}
          </div>
          <div className="min-h-0 flex-1 overflow-y-auto p-4">
            <div className="mb-3">{summary}</div>
            {body}
          </div>
        </aside>
        <div className="min-w-0 flex-1">{map}</div>
      </main>
    )
  }

  return (
    <main ref={containerRef} className="relative h-[calc(100dvh-3.5rem-1px)] overflow-hidden">
      <h1 className="sr-only">{t.citizen.title}</h1>
      <div className="absolute inset-x-0 top-0" style={{ bottom: PEEK - 8 }}>
        {map}
      </div>
      <div className="absolute inset-x-0 top-0 z-[1000] flex flex-col gap-2 p-3">{controls}</div>
      <BottomSheet
        snap={snap}
        onSnap={setSnap}
        heights={heights}
        header={summary}
        label={t.citizen.listLabel}
        expandLabel={t.citizen.resizeList}
      >
        {body}
      </BottomSheet>
    </main>
  )
}
