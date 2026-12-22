import { supabase, supabaseConfigError } from '../lib/supabase'
import { DataError, type DataErrorCode } from './types'

/**
 * The only door to Supabase for the data layer. Screens and components never import
 * the client: they call the functions of web/src/data/.
 */
export function client() {
  if (supabaseConfigError) throw new DataError('not_configured')
  return supabase
}

/** Configuration problem to show instead of the app (missing or wrong key), or null. */
export const configError: string | null = supabaseConfigError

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

const membershipLost = new Set<() => void>()

/**
 * Called when the server answers « not a member » (e.g. the worker was just removed: Realtime does
 * not deliver that DELETE through RLS), so the app can reload the membership at once.
 */
export function onMembershipLost(listener: () => void): () => void {
  membershipLost.add(listener)
  return () => void membershipLost.delete(listener)
}

/**
 * Like fail(), but an RPC error whose message is one of `codes` (a stable key raised by the
 * server, e.g. 'too_many_active') becomes a DataError with that code.
 */
export function failRpc(scope: string, error: unknown, codes: readonly DataErrorCode[]): never {
  const key = String((error as { message?: unknown })?.message ?? '').trim()
  if (key === 'not_member') for (const listener of membershipLost) listener()
  const known = codes.find((c) => c === key)
  if (known) throw new DataError(known, error)
  fail(scope, error)
}

/**
 * Server refusal with a stable key (raise exception 'not_owner' → message 'not_owner'):
 * DataError('rejected') whose message is that key. Anything else: like fail().
 */
export function failServer(scope: string, error: unknown): never {
  const key = String((error as { message?: unknown })?.message ?? '').trim()
  if (key === 'not_member') for (const listener of membershipLost) listener()
  if (/^[a-z][a-z0-9_]*$/.test(key)) throw new DataError('rejected', error, key)
  fail(scope, error)
}

/** Realtime: calls `onChange` on every change of `table` matching `filter` (e.g. 'pharmacy_id=eq.…'). */
export function subscribeTable(base: string, table: string, filter: string | undefined, onChange: () => void): () => void {
  const supabase = client()
  const channel = supabase
    .channel(channelName(base))
    .on('postgres_changes', { event: '*', schema: 'public', table, ...(filter ? { filter } : {}) }, () => onChange())
    .subscribe()
  return () => void supabase.removeChannel(channel)
}

type Broadcast = { channel: ReturnType<ReturnType<typeof client>['channel']>; listeners: Set<() => void> }
const broadcasts = new Map<string, Broadcast>()

/**
 * Public broadcast topic sent by the database (realtime.send, 025). supabase-js gives back the SAME
 * channel for the same topic: one channel per topic here, shared by every listener, closed by the last.
 */
export function subscribeBroadcast(topic: string, event: string, onMessage: () => void): () => void {
  const supabase = client()
  let entry = broadcasts.get(topic)
  if (!entry) {
    const listeners = new Set<() => void>()
    const channel = supabase
      .channel(topic, { config: { private: false } })
      .on('broadcast', { event }, () => listeners.forEach((l) => l()))
      .subscribe()
    entry = { channel, listeners }
    broadcasts.set(topic, entry)
  }
  const current = entry
  current.listeners.add(onMessage)
  return () => {
    current.listeners.delete(onMessage)
    if (current.listeners.size === 0 && broadcasts.get(topic) === current) {
      broadcasts.delete(topic)
      void supabase.removeChannel(current.channel)
    }
  }
}
