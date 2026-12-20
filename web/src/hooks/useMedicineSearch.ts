import { useEffect, useState } from 'react'
import { searchMedicines, type FoundMedicine } from '../data'

const TYPING_DELAY_MS = 200
export const MIN_QUERY = 2 // the server answers nothing to a single letter

export type MedicineSearch = {
  /** Medicines for the last answered query: they stay on screen while the next answer is coming. */
  found: FoundMedicine[]
  state: 'idle' | 'loading' | 'ok' | 'error'
}

/** Search in the whole catalog, on the server, while the citizen types. */
export function useMedicineSearch(query: string, limit: number): MedicineSearch {
  const text = query.trim()
  const [answer, setAnswer] = useState<{ text: string; found: FoundMedicine[]; failed: boolean } | null>(null)

  useEffect(() => {
    if (text.length < MIN_QUERY) return
    let active = true
    const timer = window.setTimeout(() => {
      searchMedicines(text, limit)
        .then((found) => active && setAnswer({ text, found, failed: false }))
        .catch(() => active && setAnswer({ text, found: [], failed: true })) // logged by the data layer
    }, TYPING_DELAY_MS)
    return () => {
      active = false
      window.clearTimeout(timer)
    }
  }, [text, limit])

  if (text.length < MIN_QUERY) return { found: [], state: 'idle' }
  if (answer?.text !== text) return { found: answer?.found ?? [], state: 'loading' }
  return { found: answer.found, state: answer.failed ? 'error' : 'ok' }
}
