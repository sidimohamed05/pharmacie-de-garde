import type { ReactNode } from 'react'
import { MapPin } from 'lucide-react'
import logoMark from '../../assets/logo-mark.svg'

type Props = {
  /** Top row, inline-start side (brand or back button). */
  start?: ReactNode
  /** Top row, inline-end side (actions). */
  end?: ReactNode
  /** Large Cairo heading. Wrap words in <HeroAccent> for the lime part. */
  title?: ReactNode
  subtitle?: ReactNode
  children?: ReactNode
  /**
   * Leave room under the header for a floating card that overlaps it
   * (give that card `-mt-16 relative`).
   */
  overlap?: boolean
  className?: string
}

/** Navy header with two large translucent circles (no gradient). */
export function HeroHeader({ start, end, title, subtitle, children, overlap = false, className = '' }: Props) {
  return (
    <header className={`relative overflow-hidden bg-navy px-5 pt-5 text-white ${overlap ? 'pb-22' : 'pb-6'} ${className}`}>
      <div aria-hidden="true" className="pointer-events-none absolute -top-30 -end-22 size-65 rounded-full bg-teal opacity-35" />
      <div aria-hidden="true" className="pointer-events-none absolute -bottom-12 -start-10 size-35 rounded-full bg-leaf opacity-25" />
      {(start || end) && (
        <div className="relative flex items-center justify-between gap-3">
          <div className="min-w-0">{start}</div>
          <div className="flex shrink-0 items-center gap-2">{end}</div>
        </div>
      )}
      {title && <h1 className="relative mt-6 font-display text-[30px] leading-tight font-extrabold">{title}</h1>}
      {subtitle && <p className="relative mt-1 text-[13px] text-on-navy">{subtitle}</p>}
      {children && <div className="relative">{children}</div>}
    </header>
  )
}

/** Lime part of a hero title. */
export function HeroAccent({ children }: { children: ReactNode }) {
  return <span className="text-lime">{children}</span>
}

/** Logo tile + app name + location line, for the start slot of HeroHeader. */
export function HeroBrand({ name, place }: { name: string; place?: ReactNode }) {
  return (
    <div className="flex items-center gap-2.5">
      <div className="flex size-11 shrink-0 items-center justify-center rounded-control bg-white">
        <img src={logoMark} alt="" className="h-9 w-8" />
      </div>
      <div className="min-w-0">
        <div className="font-display text-[22px] leading-tight font-extrabold">{name}</div>
        {place && (
          <div className="flex items-center gap-1 text-xs text-on-navy">
            <MapPin size={12} strokeWidth={2.4} aria-hidden="true" />
            <span className="truncate">{place}</span>
          </div>
        )}
      </div>
    </div>
  )
}
