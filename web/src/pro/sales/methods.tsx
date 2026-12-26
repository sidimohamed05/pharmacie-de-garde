import { useEffect, useState } from 'react'
import { getSaleSettings, type SalePaymentMethod } from '../../data'
import { useI18n } from '../../i18n/context'
import { methodName } from '../cart/methodName'

/** The payment methods of the pharmacy, and code → name (the list comes from the database). */
export function useMethods(pharmacyId: string): { methods: SalePaymentMethod[]; name: (code: string) => string } {
  const { lang } = useI18n()
  const [methods, setMethods] = useState<SalePaymentMethod[]>([])
  useEffect(() => {
    let active = true
    getSaleSettings(pharmacyId)
      .then((s) => active && setMethods(s.methods))
      .catch(() => undefined)
    return () => {
      active = false
    }
  }, [pharmacyId])
  return {
    methods,
    name: (code) => {
      const m = methods.find((x) => x.code === code)
      return m ? methodName(m, lang) : code
    },
  }
}

// Own light background and dark ink: readable in both themes.
const TONES: Record<string, string> = {
  cash: 'bg-[#e6f7f5] text-[#0b5f56]',
  bankily: 'bg-[#fff0dc] text-[#7a4300]',
  masrvi: 'bg-[#e5efff] text-[#1c4a99]',
  sedad: 'bg-[#f1e8ff] text-[#5b2d91]',
  bimbank: 'bg-[#fde8f1] text-[#8f1d55]',
  credit: 'bg-[#fdeaea] text-[#8c1c1c]',
}

/** Colour of a method, next to its name (never alone). */
export const methodTone = (code: string) => TONES[code] ?? 'bg-mist text-navy'
