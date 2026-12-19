import 'leaflet/dist/leaflet.css'
import { CircleMarker, MapContainer, TileLayer } from 'react-leaflet'
import { BASEMAP_ATTRIBUTION, BASEMAP_CLASS, BASEMAP_MAX_ZOOM, BASEMAP_URL, tokenColor } from './map/basemap'

/** Small read-only map preview with one point (no image assets needed). */
export function MapPreview({ lat, lng, height = 220 }: { lat: number; lng: number; height?: number }) {
  const primary = tokenColor('primary', '#0f5a3f')
  return (
    // Leaflet expects LTR; the key re-centres the map when the point changes.
    <div dir="ltr" className="overflow-hidden rounded-md border border-line" style={{ height }}>
      <MapContainer
        key={`${lat},${lng}`}
        center={[lat, lng]}
        zoom={17}
        scrollWheelZoom={false}
        style={{ height: '100%', width: '100%' }}
      >
        <TileLayer url={BASEMAP_URL} attribution={BASEMAP_ATTRIBUTION} className={BASEMAP_CLASS} maxZoom={BASEMAP_MAX_ZOOM} />
        <CircleMarker
          center={[lat, lng]}
          radius={10}
          pathOptions={{ color: '#ffffff', weight: 3, fillColor: primary, fillOpacity: 1 }}
        />
      </MapContainer>
    </div>
  )
}
