/*
 * The only place that knows where the map tiles come from. To change provider or look,
 * change this file (and nothing else).
 *
 * MapTiler when VITE_MAPTILER_KEY is set: a public key, restricted to our domains in the
 * MapTiler account. Without a key, or when MapTiler refuses it (see BaseTiles): standard
 * OpenStreetMap tiles, recolored by CSS (classes in index.css).
 */
export type MapStyle = {
  provider: 'maptiler' | 'osm'
  url: string
  attribution: string
  /** CSS class of the tile layer (filters only the tiles, never the pins). */
  className: string
  maxZoom: number
  /** MapTiler checks the Origin header, which browsers only send for CORS images. */
  crossOrigin?: 'anonymous'
  /** Must be shown on the map (free MapTiler accounts). */
  logo?: { src: string; href: string; alt: string }
}

/** MapTiler style ids, see https://docs.maptiler.com/cloud/api/maps/ */
const MAPTILER_STYLES = { light: 'streets-v4-pastel', dark: 'streets-v4-night' }

const OSM_CREDIT = '&copy; <a href="https://www.openstreetmap.org/copyright" target="_blank" rel="noreferrer">OpenStreetMap</a>'

const maptilerKey = import.meta.env.VITE_MAPTILER_KEY?.trim() ?? ''
export const hasMapTiler = maptilerKey !== ''

export function mapStyle(night: boolean, useMapTiler = hasMapTiler): MapStyle {
  if (useMapTiler && hasMapTiler) {
    const id = night ? MAPTILER_STYLES.dark : MAPTILER_STYLES.light
    return {
      provider: 'maptiler',
      url: `https://api.maptiler.com/maps/${id}/256/{z}/{x}/{y}{r}.png?key=${encodeURIComponent(maptilerKey)}`,
      attribution: `<a href="https://www.maptiler.com/copyright/" target="_blank" rel="noreferrer">&copy; MapTiler</a> ${OSM_CREDIT}`,
      className: '',
      maxZoom: 20,
      crossOrigin: 'anonymous',
      logo: { src: 'https://api.maptiler.com/resources/logo.svg', href: 'https://www.maptiler.com', alt: 'MapTiler' },
    }
  }
  return {
    provider: 'osm',
    url: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
    attribution: OSM_CREDIT,
    className: night ? 'basemap-night' : 'basemap-day',
    maxZoom: 19,
  }
}
