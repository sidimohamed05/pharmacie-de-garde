import type { Messages } from '../i18n/ar'

type ProErrorKey = keyof Messages['pro']['errors']

/** RPC / Edge Function error → translated message. The server raises stable keys like 'invalid_code'. */
export function proErrorMessage(error: unknown, t: Messages, overrides: Partial<Record<string, ProErrorKey>> = {}): string {
  const e = error as { message?: string; name?: string; status?: number } | null
  const key = (e?.message ?? '').trim()
  const mapped = overrides[key] ?? key
  if (mapped in t.pro.errors) return t.pro.errors[mapped as ProErrorKey]
  if (e?.name === 'FunctionsFetchError' || error instanceof TypeError || /fetch/i.test(key)) return t.pro.errors.network
  console.error('[pro] unmapped error', error)
  return t.pro.errors.unknown
}
