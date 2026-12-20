import { ChevronLeft, ChevronRight } from 'lucide-react'
import type { ReactNode } from 'react'
import { Link } from 'react-router'
import { useI18n } from '../i18n/context'

export type Crumb = { label: ReactNode; to: string }

/**
 * Where you are, on a computer (deep pages): « Home › Stock › Import ». Hidden on phones, where
 * the back button is enough. `current` is the page itself (not a link).
 */
export function Breadcrumb({ trail, current, tone = 'light' }: { trail: Crumb[]; current: ReactNode; tone?: 'light' | 'dark' }) {
  const { t, dir } = useI18n()
  const Sep = dir === 'rtl' ? ChevronLeft : ChevronRight
  const link = tone === 'dark' ? 'text-on-navy-muted hover:text-white' : 'text-slate hover:text-navy'
  return (
    <nav aria-label={t.common.breadcrumb} className="hidden lg:block">
      <ol className="flex flex-wrap items-center gap-1 text-[13px]">
        {trail.map((c, i) => (
          <li key={i} className="inline-flex items-center gap-1">
            <Link to={c.to} className={`rounded-sm underline-offset-2 hover:underline focus-visible:outline-2 focus-visible:outline-teal ${link}`}>
              {c.label}
            </Link>
            <Sep size={14} aria-hidden="true" className={tone === 'dark' ? 'text-on-navy-muted' : 'text-slate'} />
          </li>
        ))}
        <li aria-current="page" className={`font-semibold ${tone === 'dark' ? 'text-white' : 'text-navy'}`}>
          {current}
        </li>
      </ol>
    </nav>
  )
}
