import { Control, DomUtil } from 'leaflet'
import { useCallback, useEffect, useRef, useState } from 'react'
import { TileLayer, useMap } from 'react-leaflet'
import { useOnline } from '../../hooks/useOnline'
import { useI18n } from '../../i18n/context'
import { hasMapTiler, mapStyle } from '../../lib/map-style'

/** MapTiler refused our tiles (wrong key, domain not allowed, quota): OpenStreetMap until reload. */
let mapTilerFailed = false
const MAX_ERRORS = 3

/**
 * One check per visit. Needed because MapTiler answers a refused key with 403 AND a picture
 * (« invalid key »), which <img> shows as a normal tile: no error event.
 */
let check: Promise<boolean> | null = null
function mapTilerAccepted(): Promise<boolean> {
  check ??= fetch(mapStyle(false).url.replace('{z}/{x}/{y}{r}', '0/0/0'))
    .then((res) => res.ok)
    .catch(() => true) // offline: says nothing about the key
  return check
}

/** Tiles of every map of the app (provider and colors: lib/map-style.ts). */
export function BaseTiles({ night }: { night: boolean }) {
  const map = useMap()
  const [failed, setFailed] = useState(mapTilerFailed)
  const errors = useRef(0)
  const { t } = useI18n()
  const online = useOnline()
  // Without a connection the map shows the tiles the browser still has; missing ones = a short note.
  const [tilesMissing, setTilesMissing] = useState(false)
  const showMissing = tilesMissing && !online
  const style = mapStyle(night, hasMapTiler && !failed)
  const logo = style.logo

  const giveUp = useCallback(() => {
    if (!mapTilerFailed) console.warn('[map] MapTiler refused the tiles: check VITE_MAPTILER_KEY and its allowed origins. Using OpenStreetMap.')
    mapTilerFailed = true
    setFailed(true)
  }, [])

  useEffect(() => {
    if (!hasMapTiler || mapTilerFailed) return
    let active = true
    void mapTilerAccepted().then((ok) => {
      if (active && !ok) giveUp()
    })
    return () => {
      active = false
    }
  }, [giveUp])

  useEffect(() => {
    map.attributionControl?.setPrefix(false)
  }, [map])

  useEffect(() => {
    if (!logo) return
    const box = new Control({ position: 'bottomleft' })
    box.onAdd = () => {
      const link = DomUtil.create('a', 'map-logo') as HTMLAnchorElement
      link.href = logo.href
      link.target = '_blank'
      link.rel = 'noreferrer'
      const img = DomUtil.create('img', '', link) as HTMLImageElement
      img.src = logo.src
      img.alt = logo.alt
      return link
    }
    box.addTo(map)
    return () => void box.remove()
  }, [map, logo?.src]) // eslint-disable-line react-hooks/exhaustive-deps -- `logo` is a new object each time

  useEffect(() => {
    if (!showMissing) return
    const box = new Control({ position: 'topright' })
    box.onAdd = () => {
      const note = DomUtil.create('p', 'map-offline-note')
      note.setAttribute('role', 'status')
      note.dir = document.documentElement.dir || 'rtl'
      note.textContent = t.way.tilesMissing
      return note
    }
    box.addTo(map)
    return () => void box.remove()
  }, [map, showMissing, t])

  return (
    <TileLayer
      // The class and CORS mode are read once by Leaflet: a new style is a new layer.
      key={style.url}
      url={style.url}
      attribution={style.attribution}
      className={style.className}
      maxZoom={style.maxZoom}
      crossOrigin={style.crossOrigin ?? false}
      eventHandlers={{
        tileload: () => {
          if (navigator.onLine) setTilesMissing(false)
          errors.current = 0
        },
        tileerror: () => {
          if (!navigator.onLine) setTilesMissing(true)
          errors.current += 1
          if (style.provider === 'maptiler' && errors.current >= MAX_ERRORS) giveUp()
        },
      }}
    />
  )
}
