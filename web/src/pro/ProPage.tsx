import type { ReactNode } from 'react'
import { ChevronLeft, ChevronRight, type LucideIcon } from 'lucide-react'
import { Link } from 'react-router'
import { useI18n } from '../i18n/context'

type Props = {
  title: ReactNode
  subtitle?: ReactNode
  icon?: LucideIcon
  /** Where the back arrow goes; null = no arrow (top-level page on a phone). */
  back?: string | null
  /** Buttons on the end side of the header. */
  actions?: ReactNode
  /** narrow = forms and one-column flows; wide = lists and tables (computer). */
  width?: 'narrow' | 'wide'
  children: ReactNode
}

/**
 * A pharmacist page: navy header (title, back), content in a column below it
 * (no overlap: headings, hints and loading texts would be navy on navy).
 */
export function ProPage({ title, subtitle, icon: Icon, back = '/pro', actions, width = 'wide', children }: Props) {
  const { t, dir } = useI18n()
  const Back = dir === 'rtl' ? ChevronRight : ChevronLeft
  const column = width === 'wide' ? 'max-w-5xl' : 'max-w-2xl'
  return (
    <main>
      <header className="relative overflow-hidden bg-navy px-4 pt-4.5 pb-6 text-white lg:px-8 lg:pt-8">
        <span aria-hidden="true" className="absolute -top-30 -left-20 size-60 rounded-full bg-teal opacity-30" />
        <div className={`relative mx-auto flex ${column} items-center gap-3`}>
          {back !== null && (
            <Link
              to={back}
              aria-label={t.proNav.back}
              title={t.proNav.back}
              className="flex size-11 shrink-0 items-center justify-center rounded-control border border-white/20 bg-white/8 text-white hover:bg-white/15 focus-visible:outline-2 focus-visible:outline-lime lg:hidden"
            >
              <Back size={20} aria-hidden="true" />
            </Link>
          )}
          <div className="min-w-0 flex-1">
            <h1 className="flex items-center gap-2 font-display text-[24px] leading-tight font-extrabold lg:text-[28px]">
              {Icon && <Icon size={24} aria-hidden="true" className="shrink-0 text-lime" />}
              <span className="min-w-0">{title}</span>
            </h1>
            {subtitle && <p className="mt-0.5 truncate text-[13px] text-on-navy-muted">{subtitle}</p>}
          </div>
          {actions}
        </div>
      </header>
      <div className={`relative mx-auto mt-5 flex w-full ${column} flex-col gap-4 px-4 lg:px-8`}>{children}</div>
    </main>
  )
}
