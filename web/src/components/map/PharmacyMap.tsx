import 'leaflet/dist/leaflet.css'
import { latLngBounds, type Map as LeafletMap } from 'leaflet'
import { useEffect, useRef } from 'react'
import { MapContainer, Marker, useMap } from 'react-leaflet'
import { NOUAKCHOTT, type LatLng } from '../../lib/geo'
import { BaseTiles } from './BaseTiles'
import { pinIcon, userIcon, type PinKind } from './pins'

export type MapPoint = LatLng & { id: string; kind: PinKind; label: string }

/** Parts of the map hidden under the search and the sheet (px): points are kept out of them. */
export type MapInsets = { top: number; bottom: number; left: number; right: number }

const Z: Record<PinKind, number> = { closed: 0, open: 500, nearest: 1000 }

const animate = () => !window.matchMedia('(prefers-reduced-motion: reduce)').matches

/** Centre `at` in the visible part of the map. */
function moveTo(map: LeafletMap, at: LatLng, minZoom: number, insets: MapInsets) {
  const zoom = Math.max(map.getZoom(), minZoom)
  const target = map.project([at.lat, at.lng], zoom).add([(insets.right - insets.left) / 2, (insets.bottom - insets.top) / 2])
  map.flyTo(map.unproject(target, zoom), zoom, { duration: 0.5, animate: animate() })
}

function ViewController({
  fit,
  fitKey,
  selected,
  recenter,
  user,
  insets,
}: {
  fit: LatLng[]
  fitKey: string
  selected: MapPoint | null
  recenter: number
  user: LatLng | null
  insets: MapInsets
}) {
  const map = useMap()
  const latest = useRef({ fit, insets, user })
  useEffect(() => {
    latest.current = { fit, insets, user }
  })

  // Only when the question changes (fitKey), never on a live status update.
  useEffect(() => {
    const { fit, insets } = latest.current
    if (fit.length === 0) return
    map.fitBounds(latLngBounds(fit.map((p) => [p.lat, p.lng])), {
      paddingTopLeft: [insets.left + 40, insets.top + 56],
      paddingBottomRight: [insets.right + 40, insets.bottom + 24],
      maxZoom: 16,
      animate: false,
    })
  }, [fitKey, map])

  const id = selected?.id
  const lat = selected?.lat
  const lng = selected?.lng
  useEffect(() => {
    if (id !== undefined && lat !== undefined && lng !== undefined) moveTo(map, { lat, lng }, 15, latest.current.insets)
  }, [id, lat, lng, map])

  useEffect(() => {
    const { user, insets } = latest.current
    if (recenter > 0 && user) moveTo(map, user, 15, insets)
  }, [recenter, map])

  return null
}

export function PharmacyMap({
  points,
  fit,
  fitKey,
  selectedId,
  onSelect,
  user,
  recenter,
  insets,
  night,
  label,
}: {
  points: MapPoint[]
  /** Positions to show when `fitKey` changes. */
  fit: LatLng[]
  fitKey: string
  selectedId: string | null
  onSelect: (id: string) => void
  user: LatLng | null
  /** Incremented to go back to the user's position. */
  recenter: number
  insets: MapInsets
  night: boolean
  label: string
}) {
  return (
    <div dir="ltr" role="region" aria-label={label} className="relative z-0 h-full w-full">
      <MapContainer center={[NOUAKCHOTT.lat, NOUAKCHOTT.lng]} zoom={13} zoomControl={false} style={{ height: '100%', width: '100%' }}>
        <BaseTiles night={night} />
        {user && <Marker position={[user.lat, user.lng]} icon={userIcon} interactive={false} keyboard={false} zIndexOffset={-500} />}
        {points.map((p) => (
          <Marker
            key={p.id}
            position={[p.lat, p.lng]}
            icon={pinIcon(p.kind, p.id === selectedId)}
            title={p.label}
            zIndexOffset={p.id === selectedId ? 2000 : Z[p.kind]}
            eventHandlers={{ click: () => onSelect(p.id) }}
          />
        ))}
        <ViewController
          fit={fit}
          fitKey={fitKey}
          selected={points.find((p) => p.id === selectedId) ?? null}
          recenter={recenter}
          user={user}
          insets={insets}
        />
      </MapContainer>
    </div>
  )
}
