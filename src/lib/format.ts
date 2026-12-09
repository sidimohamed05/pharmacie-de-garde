/** Mauritanian number: +222 then 8 digits. Always LTR, Western digits, in every language. */
export function formatPhone(raw: string): string {
  const digits = raw.replace(/\D/g, '')
  const local = digits.startsWith('222') && digits.length === 11 ? digits.slice(3) : digits
  if (local.length !== 8) return raw.trim()
  return `+222 ${local.slice(0, 2)} ${local.slice(2, 4)} ${local.slice(4, 6)} ${local.slice(6, 8)}`
}
