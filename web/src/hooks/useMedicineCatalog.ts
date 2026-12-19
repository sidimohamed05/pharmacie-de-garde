import { useEffect, useState } from 'react'
import { getMedicineCatalog, type Medicine } from '../data'

/** The shared medicine catalog (empty until loaded or on error). */
export function useMedicineCatalog(): Medicine[] {
  const [catalog, setCatalog] = useState<Medicine[]>([])
  useEffect(() => {
    let active = true
    getMedicineCatalog()
      .then((list) => active && setCatalog(list))
      .catch(() => {})
    return () => {
      active = false
    }
  }, [])
  return catalog
}
