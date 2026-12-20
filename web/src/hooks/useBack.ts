import { useCallback } from 'react'
import { useNavigate } from 'react-router'

/**
 * Back button: the previous screen of the app when there is one, otherwise (a link opened directly,
 * a new tab) the logical parent screen `fallback`. react-router keeps the position in history.state.idx.
 */
export function useBack(fallback: string): () => void {
  const navigate = useNavigate()
  return useCallback(() => {
    const idx = (window.history.state as { idx?: number } | null)?.idx ?? 0
    if (idx > 0) navigate(-1)
    else navigate(fallback, { replace: true })
  }, [navigate, fallback])
}
