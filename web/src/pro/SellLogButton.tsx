import { Receipt } from 'lucide-react'
import { Link } from 'react-router'
import { useI18n } from '../i18n/context'

/** In the header of the sell section: the recent sales, where they are corrected (a worker: his own). Back returns here. */
export function SellLogButton() {
  const { t } = useI18n()
  return (
    <Link
      to="/pro/sell/recent"
      className="inline-flex min-h-11 shrink-0 items-center gap-2 rounded-control border border-white/20 bg-white/8 px-3 py-1 text-sm font-bold text-white hover:bg-white/15 focus-visible:outline-2 focus-visible:outline-lime"
    >
      <Receipt size={18} aria-hidden="true" className="shrink-0 text-lime" />
      {t.transactions.recent}
    </Link>
  )
}
