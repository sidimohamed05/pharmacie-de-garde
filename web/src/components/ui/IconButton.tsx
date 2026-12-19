import type { ButtonHTMLAttributes } from 'react'
import type { LucideIcon } from 'lucide-react'

export type IconButtonVariant = 'soft' | 'neutral' | 'surface' | 'dark' | 'onDark'

const VARIANTS: Record<IconButtonVariant, string> = {
  soft: 'bg-teal-soft text-teal-dark hover:brightness-95',
  neutral: 'bg-mist text-navy hover:bg-edge',
  surface: 'bg-white text-navy border border-edge hover:bg-mist',
  dark: 'bg-navy text-lime hover:bg-navy-deep',
  // On the navy header: translucent white.
  onDark: 'bg-white/8 text-white border border-white/20 hover:bg-white/15',
}

type Props = Omit<ButtonHTMLAttributes<HTMLButtonElement>, 'children'> & {
  icon: LucideIcon
  /** Accessible name (required: the button has no visible text). */
  label: string
  variant?: IconButtonVariant
  /** Small lime dot (e.g. unread notifications). */
  dot?: boolean
}

/** Square 44 px icon button. */
export function IconButton({ icon: Icon, label, variant = 'neutral', dot = false, className = '', type = 'button', ...rest }: Props) {
  return (
    <button
      type={type}
      aria-label={label}
      title={label}
      className={`relative inline-flex size-11 shrink-0 items-center justify-center rounded-control transition-colors focus-visible:outline-3 focus-visible:outline-offset-2 focus-visible:outline-teal disabled:cursor-not-allowed disabled:opacity-50 ${VARIANTS[variant]} ${className}`}
      {...rest}
    >
      <Icon size={20} strokeWidth={2.2} aria-hidden="true" />
      {dot && (
        <span
          aria-hidden="true"
          className={`absolute top-2 end-2 size-2.5 rounded-full border-2 bg-lime ${variant === 'onDark' || variant === 'dark' ? 'border-navy' : 'border-white'}`}
        />
      )}
    </button>
  )
}
