import type { ButtonHTMLAttributes, ReactNode } from 'react'
import type { LucideIcon } from 'lucide-react'

type ChipProps = Omit<ButtonHTMLAttributes<HTMLButtonElement>, 'children'> & {
  selected?: boolean
  icon?: LucideIcon
  children: ReactNode
}

/**
 * Selectable pill (category filters). 36 px tall; an invisible hit area extends it to 44 px.
 * Selected = navy / white, otherwise teal-soft / teal-dark.
 */
export function Chip({ selected = false, icon: Icon, className = '', type = 'button', children, ...rest }: ChipProps) {
  return (
    <button
      type={type}
      aria-pressed={selected}
      className={`relative inline-flex h-9 shrink-0 items-center gap-1.5 rounded-full px-3.5 text-[13px] font-semibold whitespace-nowrap transition-colors before:absolute before:inset-x-0 before:-inset-y-1 before:content-[''] focus-visible:outline-3 focus-visible:outline-offset-2 focus-visible:outline-teal ${selected ? 'bg-navy text-white' : 'bg-teal-soft text-teal-dark hover:brightness-95'} ${className}`}
      {...rest}
    >
      {Icon && <Icon size={15} strokeWidth={2.2} aria-hidden="true" />}
      {children}
    </button>
  )
}

/**
 * Row of chips: scrolls horizontally only, scrollbar hidden. The vertical padding holds
 * the chips' enlarged hit area, so nothing overflows vertically (no ▲▼ arrows).
 */
export function ChipRow({ label, children, className = '' }: { label?: string; children: ReactNode; className?: string }) {
  return (
    <div
      role={label ? 'group' : undefined}
      aria-label={label}
      className={`scrollbar-none -mx-1 flex gap-2 overflow-x-auto overflow-y-hidden overscroll-x-contain px-1 py-1 ${className}`}
    >
      {children}
    </div>
  )
}

export type TagTone = 'neutral' | 'highlight' | 'soft'

const TAG_TONES: Record<TagTone, string> = {
  neutral: 'bg-mist text-navy',
  highlight: 'bg-navy text-lime', // e.g. « الأقرب »
  soft: 'bg-teal-soft text-teal-dark',
}

/** Non-interactive label (price, opening hours, « الأقرب »). */
export function Tag({ tone = 'neutral', icon: Icon, children, className = '' }: { tone?: TagTone; icon?: LucideIcon; children: ReactNode; className?: string }) {
  return (
    <span className={`inline-flex items-center gap-1.5 rounded-[10px] px-2.5 py-1.5 text-xs font-semibold whitespace-nowrap ${tone === 'highlight' ? 'rounded-full font-bold' : ''} ${TAG_TONES[tone]} ${className}`}>
      {Icon && <Icon size={14} strokeWidth={2.4} aria-hidden="true" />}
      {children}
    </span>
  )
}
