import { ChevronDown, CircleAlert, CircleCheck, Eye, EyeOff, Info, LoaderCircle } from 'lucide-react'
import { useId, useState, type ButtonHTMLAttributes, type InputHTMLAttributes, type ReactNode } from 'react'
import { useI18n } from '../i18n/context'

const inputClass =
  'h-11 w-full rounded-control border border-edge bg-white px-3 text-navy placeholder:text-slate focus-visible:border-navy focus-visible:outline-2 focus-visible:outline-offset-0 focus-visible:outline-navy'

type FieldProps = InputHTMLAttributes<HTMLInputElement> & { label: string; hint?: ReactNode }

export function TextField({ label, hint, id, ...input }: FieldProps) {
  const autoId = useId()
  const inputId = id ?? autoId
  return (
    <div className="flex flex-col gap-1.5">
      <label htmlFor={inputId} className="text-sm font-medium">
        {label}
      </label>
      <input id={inputId} className={inputClass} {...input} />
      {hint && <p className="text-xs text-slate">{hint}</p>}
    </div>
  )
}

export function PasswordField({ label, hint, id, ...input }: FieldProps) {
  const { t } = useI18n()
  const autoId = useId()
  const inputId = id ?? autoId
  const [visible, setVisible] = useState(false)
  return (
    <div className="flex flex-col gap-1.5">
      <label htmlFor={inputId} className="text-sm font-medium">
        {label}
      </label>
      {/* Passwords are typed left-to-right in every language: the whole box is LTR,
          so the eye button and the padding reserved for it are always on the same (right) side. */}
      <div dir="ltr" className="relative">
        <input id={inputId} type={visible ? 'text' : 'password'} className={`${inputClass} pe-11`} {...input} />
        <button
          type="button"
          onClick={() => setVisible((v) => !v)}
          aria-label={visible ? t.auth.hidePassword : t.auth.showPassword}
          aria-pressed={visible}
          className="absolute inset-y-0 end-0 flex w-11 items-center justify-center rounded-e-control text-slate hover:text-navy"
        >
          {visible ? <EyeOff size={18} aria-hidden="true" /> : <Eye size={18} aria-hidden="true" />}
        </button>
      </div>
      {hint && <p className="text-xs text-slate">{hint}</p>}
    </div>
  )
}

type SelectProps = Omit<InputHTMLAttributes<HTMLSelectElement>, 'children'> & {
  label: string
  placeholder: string
  options: { value: string; label: string }[]
}

export function SelectField({ label, placeholder, options, id, ...select }: SelectProps) {
  const autoId = useId()
  const selectId = id ?? autoId
  return (
    <div className="flex flex-col gap-1.5">
      <label htmlFor={selectId} className="text-sm font-medium">
        {label}
      </label>
      <div className="relative">
        <select id={selectId} className={`${inputClass} appearance-none pe-10`} {...select}>
          <option value="" disabled>
            {placeholder}
          </option>
          {options.map((o) => (
            <option key={o.value} value={o.value}>
              {o.label}
            </option>
          ))}
        </select>
        <ChevronDown size={18} aria-hidden="true" className="pointer-events-none absolute inset-y-0 end-3 my-auto text-slate" />
      </div>
    </div>
  )
}

/** Mauritanian number: fixed +222 prefix, the user types the 8 digits. Always LTR. */
export function PhoneField({
  label,
  hint,
  value,
  onChange,
  id,
  ...input
}: Omit<FieldProps, 'value' | 'onChange'> & { value: string; onChange: (digits: string) => void }) {
  const autoId = useId()
  const inputId = id ?? autoId
  return (
    <div className="flex flex-col gap-1.5">
      <label htmlFor={inputId} className="text-sm font-medium">
        {label}
      </label>
      <div dir="ltr" className="flex">
        <span className="flex h-11 items-center rounded-s-control border border-e-0 border-edge bg-mist px-3 text-slate">+222</span>
        <input
          id={inputId}
          type="tel"
          inputMode="numeric"
          autoComplete="tel-national"
          pattern="[0-9]{8}"
          maxLength={8}
          className={`${inputClass} rounded-s-none`}
          value={value}
          onChange={(e) => onChange(e.target.value.replace(/\D/g, '').slice(0, 8))}
          {...input}
        />
      </div>
      {hint && <p className="text-xs text-slate">{hint}</p>}
    </div>
  )
}

type ButtonProps = ButtonHTMLAttributes<HTMLButtonElement> & {
  loading?: boolean
  loadingLabel?: string
  variant?: 'primary' | 'secondary'
}

export function Button({ loading, loadingLabel, variant = 'primary', children, disabled, className = '', ...rest }: ButtonProps) {
  const look =
    variant === 'primary'
      ? 'bg-navy text-white hover:bg-navy/90'
      : 'border border-edge bg-white text-navy hover:border-teal hover:bg-teal-soft'
  return (
    <button
      {...rest}
      disabled={disabled || loading}
      aria-busy={loading || undefined}
      className={`inline-flex h-11 items-center justify-center gap-2 rounded-control px-4 font-medium disabled:cursor-not-allowed disabled:opacity-60 ${look} ${className}`}
    >
      {loading && <LoaderCircle size={18} aria-hidden="true" className="motion-safe:animate-spin" />}
      {loading && loadingLabel ? loadingLabel : children}
    </button>
  )
}

const ALERT = {
  error: { icon: CircleAlert, className: 'border-danger text-danger' },
  success: { icon: CircleCheck, className: 'border-teal-dark text-teal-dark' },
  info: { icon: Info, className: 'border-edge text-navy' },
}

export function Alert({ kind, children }: { kind: keyof typeof ALERT; children: ReactNode }) {
  const { icon: Icon, className } = ALERT[kind]
  return (
    <div role={kind === 'error' ? 'alert' : 'status'} className={`flex items-start gap-2 rounded-control border bg-white p-3 text-sm ${className}`}>
      <Icon size={18} aria-hidden="true" className="mt-px shrink-0" />
      <div className="text-navy">{children}</div>
    </div>
  )
}
