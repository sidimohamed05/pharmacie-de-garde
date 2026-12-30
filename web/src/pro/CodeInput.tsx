import type { InputHTMLAttributes } from 'react'
import { maskCode } from '../lib/reservationCode'

type Props = Omit<InputHTMLAttributes<HTMLInputElement>, 'value' | 'onChange'> & { value: string; onValue: (value: string) => void }

/** The field of a reservation code, masked as it is typed (lib/reservationCode). */
export function CodeInput({ value, onValue, className = '', ...rest }: Props) {
  return (
    <input
      {...rest}
      dir="ltr"
      autoComplete="off"
      autoCapitalize="characters"
      spellCheck={false}
      placeholder="DW-XXXX"
      className={`h-11 rounded-control border border-edge bg-white px-3 font-semibold tracking-wider uppercase ${className}`}
      value={value}
      onChange={(e) => {
        const field = e.target
        const next = maskCode(field.value, field.selectionStart ?? field.value.length, value, (e.nativeEvent as InputEvent).inputType)
        // Written here so the caret stays where the typist is.
        field.value = next.value
        field.setSelectionRange(next.caret, next.caret)
        onValue(next.value)
      }}
    />
  )
}
