import { ShoppingCart } from 'lucide-react'
import { Link } from 'react-router'
import { useI18n } from '../../i18n/context'

/** On top of a « boxes already here » form: the way to record them as bought. */
export function StockInLink({ to }: { to: string }) {
  const { t } = useI18n()
  return (
    <Link to={to} className="inline-flex min-h-11 items-center gap-2 rounded-control border-2 border-navy bg-white px-3 py-2 text-sm font-bold text-navy hover:bg-mist">
      <ShoppingCart size={18} aria-hidden="true" className="shrink-0" />
      {t.pro.stock.stockInLink}
    </Link>
  )
}
