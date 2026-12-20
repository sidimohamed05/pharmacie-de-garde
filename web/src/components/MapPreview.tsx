import 'leaflet/dist/leaflet.css'
import { MapContainer, Marker } from 'react-leaflet'
import { useMapNight } from '../hooks/useMapNight'
import { BaseTiles } from './map/BaseTiles'
import { pinIcon } from './map/pins'

/** Small map with one pharmacy, same tiles and pins as /map (day or night). */
export function MapPreview({ lat, lng, height = 220, open = true }: { lat: number; lng: number; height?: number; open?: boolean }) {
  const { night } = useMapNight()
  return (
    // Leaflet expects LTR; the key re-centres the map when the point changes.
    <div dir="ltr" className={`relative z-0 overflow-hidden rounded-2xl ${night ? 'map-night' : ''}`} style={{ height }}>
      <MapContainer key={`${lat},${lng}`} center={[lat, lng]} zoom={16} scrollWheelZoom={false} style={{ height: '100%', width: '100%' }}>
        <BaseTiles night={night} />
        <Marker position={[lat, lng]} icon={pinIcon(open ? 'open' : 'closed')} interactive={false} keyboard={false} />
      </MapContainer>
    </div>
  )
}
