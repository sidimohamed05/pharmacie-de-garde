// Our own validation messages instead of the browser's (which follow the browser's language, not the app's).
// Forms keep their declarative constraints (required, minLength, type="email"…) and are rendered with
// noValidate; on submit, <Form> asks the browser which field is wrong and we word the reason.

export type ValidationKey = 'required' | 'email' | 'url' | 'short' | 'long' | 'min' | 'max' | 'number' | 'format'

export type ValidationProblem = { key: ValidationKey; limit?: string } | { custom: string }

type Checked = HTMLInputElement | HTMLSelectElement | HTMLTextAreaElement

export function isChecked(el: Element): el is Checked {
  return el instanceof HTMLInputElement || el instanceof HTMLSelectElement || el instanceof HTMLTextAreaElement
}

/** Why this field is refused, or null when it is fine (or not validated at all). */
export function validationProblem(el: Checked): ValidationProblem | null {
  if (!el.willValidate) return null
  const v = el.validity
  // Browsers flag tooShort only after a user edit; a pasted or restored value is checked here too.
  if (!(el instanceof HTMLSelectElement) && el.value !== '' && !v.customError) {
    const trimmed = el.value.trim()
    if (el.required && trimmed === '') return { key: 'required' }
    const length = el.type === 'password' ? el.value.length : trimmed.length
    if (el.minLength > 0 && length < el.minLength) return { key: 'short', limit: String(el.minLength) }
    if (el.maxLength > 0 && el.value.length > el.maxLength) return { key: 'long', limit: String(el.maxLength) }
  }
  if (v.valid) return null
  // Set by our own fields (e.g. PhoneField) with an already translated text.
  if (v.customError) return { custom: el.validationMessage }
  if (v.valueMissing) return { key: 'required' }
  if (v.badInput) return { key: 'number' }
  if (v.typeMismatch) return { key: el.type === 'email' ? 'email' : el.type === 'url' ? 'url' : 'format' }
  if (v.tooShort) return { key: 'short', limit: String((el as HTMLInputElement).minLength) }
  if (v.tooLong) return { key: 'long', limit: String((el as HTMLInputElement).maxLength) }
  if (v.rangeUnderflow) return { key: 'min', limit: (el as HTMLInputElement).min }
  if (v.rangeOverflow) return { key: 'max', limit: (el as HTMLInputElement).max }
  return { key: 'format' }
}
