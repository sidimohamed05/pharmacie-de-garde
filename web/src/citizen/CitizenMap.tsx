import 'leaflet/dist/leaflet.css'
import { useEffect, useMemo } from 'react'
import { CircleMarker, MapContainer, TileLayer, Tooltip, useMap, ZoomControl } from 'react-leaflet'
import { BASEMAP_ATTRIBUTION, BASEMAP_CLASS, BASEMAP_MAX_ZOOM, BASEMAP_URL, tokenColor } from '../components/map/basemap'
import { NOUAKCHOTT, type LatLng } from '../lib/geo'

export type MapPoint = { id: string; name: string; lat: number; lng: number; open: boolean }

/** Moves the view: to the selected pharmacy, to the user, or around the results. */
function ViewController({
  points,
  selected,
  user,
  fitKey,
  bottomInset,
}: {
  points: MapPoint[]
  selected: MapPoint | null
  user: LatLng | null
  fitKey: string
  bottomInset: number
}) {
  const map = useMap()

  // Fit the results whenever the search changes (fitKey), not on every live status update.
  useEffect(() => {
    if (points.length === 0) return
    if (points.length === 1) {
      map.setView([points[0].lat, points[0].lng], 15)
      return
    }
    map.fitBounds(
      points.map((p) => [p.lat, p.lng] as [number, number]),
      { padding: [48, 48], maxZoom: 15 },
    )
    // eslint-disable-next-line react-hooks/exhaustive-deps -- deliberately keyed on the search only
  }, [fitKey, map])

  // Primitive deps: a live status update must not move the map again.
  const selLat = selected?.lat
  const selLng = selected?.lng
  useEffect(() => {
    if (selLat === undefined || selLng === undefined) return
    const zoom = Math.max(map.getZoom(), 15)
    // Keep the point visible above the part of the map covered by the bottom sheet.
    const target = map.project([selLat, selLng], zoom).add([0, bottomInset / 2])
    map.flyTo(map.unproject(target, zoom), zoom, { duration: 0.5 })
  }, [selLat, selLng, map, bottomInset])

  useEffect(() => {
    if (user) map.flyTo([user.lat, user.lng], Math.max(map.getZoom(), 14), { duration: 0.5 })
  }, [user, map])

  return null
}

/** Pharmacies as simple circles: open = open color, closed = grey, selected = accent ring. */
export function CitizenMap({
  points,
  selectedId,
  onSelect,
  user,
  fitKey,
  bottomInset = 0,
  label,
}: {
  points: MapPoint[]
  selectedId: string | null
  onSelect: (id: string) => void
  user: LatLng | null
  fitKey: string
  bottomInset?: number
  label: string
}) {
  const colors = useMemo(
    () => ({
      open: tokenColor('open', '#1e7a46'),
      closed: tokenColor('fg-muted', '#5f5f5a'),
      accent: tokenColor('accent', '#3dbe8b'),
      primary: tokenColor('primary', '#0f5a3f'),
    }),
    [],
  )
  // Open pharmacies are drawn last, so they stay on top of closed ones.
  const ordered = useMemo(() => [...points].sort((a, b) => Number(a.open) - Number(b.open)), [points])
  const selected = points.find((p) => p.id === selectedId) ?? null

  return (
    <div dir="ltr" role="region" aria-label={label} className="h-full w-full">
      <MapContainer
        center={[NOUAKCHOTT.lat, NOUAKCHOTT.lng]}
        zoom={12}
        zoomControl={false}
        style={{ height: '100%', width: '100%' }}
      >
        <TileLayer url={BASEMAP_URL} attribution={BASEMAP_ATTRIBUTION} className={BASEMAP_CLASS} maxZoom={BASEMAP_MAX_ZOOM} />
        <ZoomControl position="bottomleft" />
        {ordered.map((p) => (
          <CircleMarker
            key={p.id}
            center={[p.lat, p.lng]}
            radius={p.open ? 9 : 7}
            pathOptions={{
              color: '#ffffff',
              weight: 2,
              fillColor: p.open ? colors.open : colors.closed,
              fillOpacity: p.open ? 1 : 0.7,
            }}
            eventHandlers={{ click: () => onSelect(p.id) }}
          >
            <Tooltip direction="top" offset={[0, -8]}>
              {p.name}
            </Tooltip>
          </CircleMarker>
        ))}
        {selected && (
          <CircleMarker
            center={[selected.lat, selected.lng]}
            radius={15}
            interactive={false}
            pathOptions={{ color: colors.accent, weight: 3, fill: false }}
          />
        )}
        {user && (
          <CircleMarker
            center={[user.lat, user.lng]}
            radius={7}
            interactive={false}
            pathOptions={{ color: '#ffffff', weight: 3, fillColor: colors.primary, fillOpacity: 1 }}
          />
        )}
        <ViewController points={points} selected={selected} user={user} fitKey={fitKey} bottomInset={bottomInset} />
      </MapContainer>
    </div>
  )
}
