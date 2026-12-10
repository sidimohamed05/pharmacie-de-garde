import 'leaflet/dist/leaflet.css'
import { MapContainer, TileLayer } from 'react-leaflet'
import { NOUAKCHOTT } from '../../lib/geo'
import { BASEMAP_ATTRIBUTION, BASEMAP_CLASS, BASEMAP_MAX_ZOOM, BASEMAP_URL } from './basemap'

/**
 * Still, very faint map of Nouakchott used as a page background: no markers, no controls,
 * no interaction. Only the tiles are faded (`.basemap-faint`); the OpenStreetMap attribution
 * stays at full contrast and clickable. Text must never sit on it: put it on a surface.
 */
export function BackdropMap({ zoom = 13 }: { zoom?: number }) {
  return (
    // Leaflet expects LTR.
    <div dir="ltr" className="backdrop-map absolute inset-0 -z-10">
      <MapContainer
        center={[NOUAKCHOTT.lat, NOUAKCHOTT.lng]}
        zoom={zoom}
        zoomControl={false}
        dragging={false}
        scrollWheelZoom={false}
        doubleClickZoom={false}
        touchZoom={false}
        boxZoom={false}
        keyboard={false}
        style={{ height: '100%', width: '100%' }}
      >
        <TileLayer
          url={BASEMAP_URL}
          attribution={BASEMAP_ATTRIBUTION}
          className={`${BASEMAP_CLASS} basemap-faint`}
          maxZoom={BASEMAP_MAX_ZOOM}
        />
      </MapContainer>
    </div>
  )
}
