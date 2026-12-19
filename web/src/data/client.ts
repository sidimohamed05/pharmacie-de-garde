import { supabase, supabaseConfigError } from '../lib/supabase'
import { DataError } from './types'

/**
 * The only door to Supabase for the data layer. Screens and components never import
 * the client: they call the functions of web/src/data/.
 */
export function client() {
  if (supabaseConfigError) throw new DataError('not_configured')
  return supabase
}

/** Turns a Supabase error into a DataError (logged once, here). */
export function fail(scope: string, error: unknown): never {
  console.error(`[data:${scope}]`, error)
  const message = error instanceof Error ? error.message : String((error as { message?: unknown })?.message ?? '')
  throw new DataError(/fetch|network/i.test(message) ? 'network' : 'unknown', error)
}

let channelSeq = 0
/** Unique Realtime channel name (two screens may listen to the same table). */
export function channelName(base: string): string {
  channelSeq += 1
  return `${base}-${channelSeq}`
}

/** Postgres "invalid input syntax" (e.g. an id that is not a uuid): treated as "not found". */
export function isInvalidId(error: { code?: string } | null): boolean {
  return error?.code === '22P02'
}
