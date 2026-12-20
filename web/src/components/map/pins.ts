import { divIcon, type DivIcon } from 'leaflet'

/** Pins of design/mockups/Map.dc.html; shapes and colors are in index.css (.map-pin). */
export type PinKind = 'nearest' | 'open' | 'closed'

const CROSS = '<svg aria-hidden="true" viewBox="0 0 24 24"><path d="M9 3h6v6h6v6h-6v6H9v-6H3V9h6z"/></svg>'
const SIZE: Record<PinKind, number> = { nearest: 48, open: 38, closed: 26 }

const cache = new Map<string, DivIcon>()

export function pinIcon(kind: PinKind, selected = false): DivIcon {
  const key = `${kind}:${selected}`
  let icon = cache.get(key)
  if (!icon) {
    const size = SIZE[kind]
    icon = divIcon({
      className: `map-pin map-pin-${kind} ${selected ? 'map-pin-selected' : ''}`,
      html: `${kind === 'nearest' ? '<i class="map-pin-pulse"></i>' : ''}<b>${kind === 'closed' ? '' : CROSS}</b>`,
      iconSize: [size, size],
      // The tip of the rotated square is below the box.
      iconAnchor: [size / 2, size * 1.2],
    })
    cache.set(key, icon)
  }
  return icon
}

export const userIcon = divIcon({ className: 'map-user', html: '', iconSize: [20, 20], iconAnchor: [10, 10] })
