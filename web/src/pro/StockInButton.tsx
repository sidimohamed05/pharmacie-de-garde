import { PackagePlus } from 'lucide-react'
import { Link } from 'react-router'
import { useI18n } from '../i18n/context'
import { stockInPath } from './purchases/stockIn'
import { useCanStockIn } from './useCanStockIn'

/** « Receive goods », big, in the header of the stock section. `supplier` preselects one. */
export function StockInButton({ supplier }: { supplier?: string | null }) {
  const { t } = useI18n()
  if (!useCanStockIn()) return null
  return (
    <Link
      to={supplier ? `${stockInPath()}?supplier=${encodeURIComponent(supplier)}` : stockInPath()}
      className="inline-flex min-h-12 shrink-0 items-center gap-2 rounded-control bg-lime px-4 py-1 text-[15px] font-extrabold text-navy focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-lime"
    >
      <PackagePlus size={22} aria-hidden="true" className="shrink-0" />
      {t.purchases.stockIn}
    </Link>
  )
}
