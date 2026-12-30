import { useState } from 'react'
import logoMark from '../../assets/logo-mark.svg'
import { readStorage, writeStorage } from '../../lib/storage'

/*
 * The width of the paper in the printer of this device (the printer belongs to the counter, not to the pharmacy's
 * account). Thermal rolls print less than their width: 72 mm on an 80 mm roll, 48 mm on a 58 mm one.
 */
export type PaperWidth = '80' | '58' | 'a4'

export const PAPER_WIDTHS: PaperWidth[] = ['80', '58', 'a4']
export const PRINT_AREA: Record<PaperWidth, string> = { '80': '72mm', '58': '48mm', a4: '180mm' }

/** The logo printed on top: the pharmacy's, else the app's. */
export const invoiceLogo = (invoice: { logo: string | null }) => invoice.logo ?? logoMark

const KEY = 'dawai.invoicePaper'

export function usePaperWidth(): [PaperWidth, (width: PaperWidth) => void] {
  const [width, setWidth] = useState<PaperWidth>(() => PAPER_WIDTHS.find((w) => w === readStorage(KEY)) ?? '80')
  return [
    width,
    (next) => {
      writeStorage(KEY, next)
      setWidth(next)
    },
  ]
}
