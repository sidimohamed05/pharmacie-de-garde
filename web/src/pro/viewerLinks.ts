import { useCallback, useEffect, useState } from 'react'
import { getMyViewerLinks, getPharmacyViewerLinks, type PharmacyViewerLink, type ViewerLink } from '../data'

const POLL_MS = 30_000

/**
 * The viewer's own links (active, invitations to answer, requests waiting), read again every 30 s and when
 * the app comes back to the front: the owner may answer, or unlink, while the viewer is looking elsewhere.
 */
export function useMyViewerLinks(): { links: ViewerLink[]; loading: boolean; reload: () => Promise<void> } {
  const [links, setLinks] = useState<ViewerLink[]>([])
  const [loading, setLoading] = useState(true)
  const reload = useCallback(async () => {
    try {
      setLinks(await getMyViewerLinks())
    } catch {
      // logged by the data layer; keep what is shown
    }
    setLoading(false)
  }, [])
  useEffect(() => {
    void reload()
    const timer = window.setInterval(() => void reload(), POLL_MS)
    const onVisible = () => document.visibilityState === 'visible' && void reload()
    document.addEventListener('visibilitychange', onVisible)
    return () => {
      window.clearInterval(timer)
      document.removeEventListener('visibilitychange', onVisible)
    }
  }, [reload])
  return { links, loading, reload }
}

/** The owner's list of viewers of one pharmacy (same refresh rhythm). `enabled` false: nothing is read. */
export function usePharmacyViewerLinks(pharmacyId: string, enabled = true): { links: PharmacyViewerLink[]; loading: boolean; reload: () => Promise<void> } {
  const [links, setLinks] = useState<PharmacyViewerLink[]>([])
  const [loading, setLoading] = useState(enabled)
  const reload = useCallback(async () => {
    if (!enabled) return
    try {
      setLinks(await getPharmacyViewerLinks(pharmacyId))
    } catch {
      // logged by the data layer
    }
    setLoading(false)
  }, [pharmacyId, enabled])
  useEffect(() => {
    if (!enabled) return
    setLoading(true)
    void reload()
    const timer = window.setInterval(() => void reload(), POLL_MS)
    const onVisible = () => document.visibilityState === 'visible' && void reload()
    document.addEventListener('visibilitychange', onVisible)
    return () => {
      window.clearInterval(timer)
      document.removeEventListener('visibilitychange', onVisible)
    }
  }, [reload, enabled])
  return { links, loading, reload }
}
