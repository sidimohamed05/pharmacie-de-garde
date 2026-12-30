import { ClipboardList } from 'lucide-react'
import { Link } from 'react-router'
import { useI18n } from '../i18n/context'
import { useCanStockIn } from './useCanStockIn'

/** Next to « إدخال بضاعة »: the purchase invoices and their drafts, for those who may record one. */
export function PurchasesLogButton() {
  const { t } = useI18n()
  if (!useCanStockIn()) return null
  return (
    <Link
      to="/pro/purchases"
      className="inline-flex min-h-11 shrink-0 items-center gap-2 rounded-control border border-white/20 bg-white/8 px-3 py-1 text-sm font-bold text-white hover:bg-white/15 focus-visible:outline-2 focus-visible:outline-lime"
    >
      <ClipboardList size={18} aria-hidden="true" className="shrink-0 text-lime" />
      {t.purchases.log}
    </Link>
  )
}
