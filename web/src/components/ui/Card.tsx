import type { HTMLAttributes } from 'react'

type Props = HTMLAttributes<HTMLDivElement> & {
  /** Floating card (e.g. overlapping the navy header): large radius + soft navy shadow. */
  elevated?: boolean
  /** Highlighted choice: 2 px teal border. */
  selected?: boolean
  padding?: 'none' | 'sm' | 'md'
}

const PADDING = { none: '', sm: 'p-3.5', md: 'p-4' }

export function Card({ elevated = false, selected = false, padding = 'md', className = '', ...rest }: Props) {
  return (
    <div
      className={`bg-white text-navy ${elevated ? 'rounded-[24px] shadow-float' : 'rounded-card'} ${selected ? 'border-2 border-teal' : ''} ${PADDING[padding]} ${className}`}
      {...rest}
    />
  )
}
