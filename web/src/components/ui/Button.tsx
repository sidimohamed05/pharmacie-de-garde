import type { ButtonHTMLAttributes } from 'react'
import { LoaderCircle, type LucideIcon } from 'lucide-react'

export type ButtonVariant = 'primary' | 'dark' | 'soft' | 'ghost' | 'danger'
export type ButtonSize = 'md' | 'lg'

const VARIANTS: Record<ButtonVariant, string> = {
  primary: 'bg-lime text-navy hover:brightness-95',
  dark: 'bg-navy text-lime hover:bg-navy-deep',
  soft: 'bg-teal-soft text-teal-dark hover:brightness-95',
  ghost: 'bg-transparent text-navy hover:bg-mist',
  danger: 'bg-transparent text-danger hover:bg-danger-soft',
}

const SIZES: Record<ButtonSize, string> = {
  // Both sizes keep a touch target of at least 44 px.
  md: 'h-11 rounded-control px-4 text-sm font-semibold gap-2',
  lg: 'h-14 rounded-button px-5 font-display text-[17px] font-extrabold gap-2',
}

type Props = ButtonHTMLAttributes<HTMLButtonElement> & {
  variant?: ButtonVariant
  size?: ButtonSize
  icon?: LucideIcon
  loading?: boolean
  fullWidth?: boolean
}

export function Button({
  variant = 'primary',
  size = 'md',
  icon: Icon,
  loading = false,
  fullWidth = false,
  disabled,
  className = '',
  children,
  type = 'button',
  ...rest
}: Props) {
  const iconSize = size === 'lg' ? 20 : 18
  return (
    <button
      type={type}
      disabled={disabled || loading}
      aria-busy={loading || undefined}
      className={`inline-flex shrink-0 items-center justify-center whitespace-nowrap transition-colors focus-visible:outline-3 focus-visible:outline-offset-2 focus-visible:outline-teal disabled:cursor-not-allowed disabled:opacity-50 ${VARIANTS[variant]} ${SIZES[size]} ${fullWidth ? 'w-full' : ''} ${className}`}
      {...rest}
    >
      {loading ? (
        <LoaderCircle size={iconSize} strokeWidth={2.2} className="animate-spin" aria-hidden="true" />
      ) : (
        Icon && <Icon size={iconSize} strokeWidth={2.2} aria-hidden="true" />
      )}
      {children}
    </button>
  )
}
