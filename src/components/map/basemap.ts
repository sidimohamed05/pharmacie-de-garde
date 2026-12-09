/*
 * Calm basemap without any API key: standard OpenStreetMap tiles, muted by a CSS filter
 * applied to the tile layer only (class BASEMAP_CLASS, see index.css), so markers keep their colors.
 * The OpenStreetMap attribution is required and must stay visible.
 */
export const BASEMAP_URL = 'https://tile.openstreetmap.org/{z}/{x}/{y}.png'
export const BASEMAP_ATTRIBUTION = '&copy; <a href="https://www.openstreetmap.org/copyright">OpenStreetMap</a>'
export const BASEMAP_MAX_ZOOM = 19
export const BASEMAP_CLASS = 'basemap-muted'

/** A design token color (from index.css), for Leaflet paths that need a plain color string. */
export function tokenColor(name: string, fallback: string): string {
  if (typeof document === 'undefined') return fallback
  return getComputedStyle(document.documentElement).getPropertyValue(`--color-${name}`).trim() || fallback
}
