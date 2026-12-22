import { ChevronDown, CircleAlert, CircleCheck, Eye, EyeOff, Info, LoaderCircle } from 'lucide-react'
import {
  useId,
  useState,
  type ButtonHTMLAttributes,
  type ChangeEvent,
  type FormHTMLAttributes,
  type InputHTMLAttributes,
  type ReactNode,
  type SyntheticEvent,
} from 'react'
import { useI18n } from '../i18n/context'
import { localDigits, PHONE_DIGITS, phoneProblem } from '../lib/phone'
import { isChecked, validationProblem, type ValidationProblem } from '../lib/validity'
import { Ltr, Num } from './Numbers'
import { Template } from './Template'

const inputClass =
  'h-11 w-full rounded-control border border-edge bg-white px-3 text-navy placeholder:text-slate focus-visible:border-navy focus-visible:outline-2 focus-visible:outline-offset-0 focus-visible:outline-navy'

type FieldProps = InputHTMLAttributes<HTMLInputElement> & { label: string; hint?: ReactNode }

/** A validation problem in the app's language (numbers through <Num>, dates and the like kept LTR). */
export function ValidationText({ problem }: { problem: ValidationProblem }) {
  const { t } = useI18n()
  if ('custom' in problem) return <>{problem.custom}</>
  const limit = problem.limit ?? ''
  return <Template text={t.validation[problem.key]} values={{ limit: /^\d+$/.test(limit) ? <Num value={Number(limit)} /> : <Ltr>{limit}</Ltr> }} />
}

/**
 * Field-side half of our validation: <Form> fires `invalid` on each refused field, the field words
 * the reason under itself (in place of the hint) until the user changes the value.
 */
function useFieldProblem<E extends HTMLInputElement | HTMLSelectElement>(
  onInvalid: ((e: SyntheticEvent<E>) => void) | undefined,
  onChange: ((e: ChangeEvent<E>) => void) | undefined,
  messageId: string,
) {
  const [problem, setProblem] = useState<ValidationProblem | null>(null)
  return {
    problem,
    props: {
      'data-own-message': '',
      'aria-describedby': messageId,
      onInvalid: (e: SyntheticEvent<E>) => {
        e.preventDefault() // never the browser's bubble
        setProblem(validationProblem(e.currentTarget))
        onInvalid?.(e)
      },
      onChange: (e: ChangeEvent<E>) => {
        setProblem(null)
        onChange?.(e)
      },
    },
  }
}

function FieldMessage({ id, problem, hint }: { id: string; problem: ValidationProblem | null; hint?: ReactNode }) {
  if (problem)
    return (
      <p id={id} role="alert" className="inline-flex items-center gap-1 text-xs font-medium text-danger">
        <CircleAlert size={14} aria-hidden="true" className="shrink-0" />
        <span>
          <ValidationText problem={problem} />
        </span>
      </p>
    )
  return hint ? (
    <p id={id} className="text-xs text-slate">
      {hint}
    </p>
  ) : null
}

export function TextField({ label, hint, id, onInvalid, onChange, ...input }: FieldProps) {
  const autoId = useId()
  const inputId = id ?? autoId
  const field = useFieldProblem(onInvalid, onChange, `${inputId}-message`)
  return (
    <div className="flex flex-col gap-1.5">
      <label htmlFor={inputId} className="text-sm font-medium">
        {label}
      </label>
      <input id={inputId} className={`${inputClass} aria-invalid:border-danger`} {...field.props} {...input} aria-invalid={input['aria-invalid'] || (field.problem ? true : undefined)} />
      <FieldMessage id={`${inputId}-message`} problem={field.problem} hint={hint} />
    </div>
  )
}

export function PasswordField({ label, hint, id, onInvalid, onChange, ...input }: FieldProps) {
  const { t } = useI18n()
  const autoId = useId()
  const inputId = id ?? autoId
  const [visible, setVisible] = useState(false)
  const field = useFieldProblem(onInvalid, onChange, `${inputId}-message`)
  return (
    <div className="flex flex-col gap-1.5">
      <label htmlFor={inputId} className="text-sm font-medium">
        {label}
      </label>
      {/* Passwords are typed left-to-right in every language: the whole box is LTR,
          so the eye button and the padding reserved for it are always on the same (right) side. */}
      <div dir="ltr" className="relative">
        <input id={inputId} type={visible ? 'text' : 'password'} className={`${inputClass} pe-11 aria-invalid:border-danger`} {...field.props} {...input} aria-invalid={input['aria-invalid'] || (field.problem ? true : undefined)} />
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
      <FieldMessage id={`${inputId}-message`} problem={field.problem} hint={hint} />
    </div>
  )
}

type SelectProps = Omit<InputHTMLAttributes<HTMLSelectElement>, 'children'> & {
  label: string
  placeholder: string
  options: { value: string; label: string }[]
}

export function SelectField({ label, placeholder, options, id, onInvalid, onChange, ...select }: SelectProps) {
  const autoId = useId()
  const selectId = id ?? autoId
  const field = useFieldProblem(onInvalid, onChange, `${selectId}-message`)
  return (
    <div className="flex flex-col gap-1.5">
      <label htmlFor={selectId} className="text-sm font-medium">
        {label}
      </label>
      <div className="relative">
        <select id={selectId} className={`${inputClass} appearance-none pe-10 aria-invalid:border-danger`} {...field.props} {...select} aria-invalid={select['aria-invalid'] || (field.problem ? true : undefined)}>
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
      <FieldMessage id={`${selectId}-message`} problem={field.problem} />
    </div>
  )
}

/**
 * Mauritanian number: fixed +222 prefix, the user types (or pastes) the number. +222, 00222, spaces and
 * Arabic-Indic digits are accepted and cleaned; `value` is always the local digits (8 when valid).
 * A clear message appears while typing (wrong first digit, too long) or on leaving the field (too short);
 * <Form> refuses to submit until the number is right.
 */
export function PhoneField({
  label,
  hint,
  value,
  onChange,
  id,
  look = 'form',
  required,
  onBlur,
  ...input
}: Omit<FieldProps, 'value' | 'onChange'> & { value: string; onChange: (digits: string) => void; look?: 'form' | 'sheet' }) {
  const { t } = useI18n()
  const autoId = useId()
  const inputId = id ?? autoId
  const messageId = `${inputId}-message`
  const [touched, setTouched] = useState(false)
  const problem = phoneProblem(value) ?? (required && touched && value === '' ? 'short' : null)
  const shown = problem === 'short' && !touched ? null : problem
  const message = problem ? t.phone[problem] : ''
  const sheet = look === 'sheet'
  return (
    <div className="flex flex-col gap-1.5">
      <div className="flex items-baseline justify-between gap-2">
        <label htmlFor={inputId} className={sheet ? 'text-sm font-semibold' : 'text-sm font-medium'}>
          {label}
        </label>
        {/* How many of the 8 digits are typed (+222 not counted). */}
        <span aria-hidden="true" className={`text-xs tabular-nums ${value.length === PHONE_DIGITS ? 'font-semibold text-teal-dark' : 'text-slate'}`}>
          <Ltr>
            <Num value={value.length} />/<Num value={PHONE_DIGITS} />
          </Ltr>
        </span>
      </div>
      <div dir="ltr" className="flex">
        <span
          className={`flex items-center rounded-s-control border border-e-0 border-edge px-3 ${sheet ? 'h-12 bg-white font-semibold text-slate' : 'h-11 bg-mist text-slate'}`}
        >
          +222
        </span>
        <input
          id={inputId}
          type="tel"
          inputMode="tel"
          autoComplete="tel-national"
          required={required}
          data-own-message=""
          aria-invalid={shown ? true : undefined}
          aria-describedby={messageId}
          className={
            sheet
              ? 'h-12 w-full rounded-control rounded-s-none border border-edge bg-mist px-3.5 text-[15px] tracking-wider text-navy placeholder:text-slate focus-visible:border-teal focus-visible:outline-2 focus-visible:outline-teal aria-invalid:border-danger'
              : `${inputClass} rounded-s-none aria-invalid:border-danger`
          }
          placeholder="22 45 67 89"
          value={value}
          ref={(el) => el?.setCustomValidity(message)}
          onChange={(e) => onChange(localDigits(e.target.value))}
          onBlur={(e) => {
            setTouched(true)
            onBlur?.(e)
          }}
          onInvalid={(e) => {
            e.preventDefault()
            setTouched(true)
          }}
          {...input}
        />
      </div>
      <p id={messageId} aria-live="polite" className={`text-xs ${shown ? 'inline-flex items-center gap-1 font-medium text-danger' : 'text-slate'}`}>
        {shown ? (
          <>
            <CircleAlert size={14} aria-hidden="true" className="shrink-0" />
            {t.phone[shown]}
          </>
        ) : (
          hint
        )}
      </p>
    </div>
  )
}

/**
 * Every form of the app: the browser's own bubbles (in the browser's language) are off (noValidate);
 * on submit each refused field is told (`invalid`) and words the reason itself, in our language.
 * A plain <input> that cannot do so gets the reason, with its label, in an alert at the end of the form.
 */
export function Form({
  onSubmit,
  onChange,
  beforeCheck,
  children,
  ...form
}: FormHTMLAttributes<HTMLFormElement> & {
  /** Runs before the fields are checked; return false to stop there (e.g. to move a value elsewhere). */
  beforeCheck?: () => boolean
}) {
  const [fallback, setFallback] = useState<{ label: string; problem: ValidationProblem } | null>(null)
  const submit = (event: Parameters<NonNullable<FormHTMLAttributes<HTMLFormElement>['onSubmit']>>[0]) => {
    if (beforeCheck && !beforeCheck()) {
      event.preventDefault()
      return
    }
    const refused = Array.from(event.currentTarget.elements)
      .filter(isChecked)
      .map((el) => ({ el, problem: validationProblem(el) }))
      .filter((r): r is { el: (typeof r)['el']; problem: ValidationProblem } => r.problem !== null)
    if (refused.length > 0) {
      event.preventDefault()
      for (const { el } of refused) el.dispatchEvent(new Event('invalid', { cancelable: true }))
      const first = refused[0]
      first.el.focus()
      setFallback(
        first.el.hasAttribute('data-own-message')
          ? null
          : { label: first.el.labels?.[0]?.textContent?.trim() || first.el.getAttribute('aria-label') || '', problem: first.problem },
      )
      return
    }
    setFallback(null)
    onSubmit?.(event)
  }
  return (
    <form
      noValidate
      {...form}
      onSubmit={submit}
      onChange={(event) => {
        setFallback(null)
        onChange?.(event)
      }}
    >
      {children}
      {fallback && (
        // basis-full: on its own line in row-wrapped forms too
        <div className="basis-full">
          <Alert kind="error">
            {fallback.label && <>{fallback.label}: </>}
            <ValidationText problem={fallback.problem} />
          </Alert>
        </div>
      )}
    </form>
  )
}

type ButtonProps = ButtonHTMLAttributes<HTMLButtonElement> & {
  loading?: boolean
  loadingLabel?: string
  variant?: 'primary' | 'secondary' | 'danger'
}

export function Button({ loading, loadingLabel, variant = 'primary', children, disabled, className = '', ...rest }: ButtonProps) {
  const look =
    variant === 'primary'
      ? 'bg-navy text-white hover:bg-navy/90'
      : variant === 'danger'
        ? 'bg-danger text-white hover:bg-danger/90'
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
