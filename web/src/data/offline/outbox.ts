import { createReservation } from '../reservations'
import { DataError, RESERVATION_ERROR_CODES, type NewReservation, type ReservationErrorCode } from '../types'
import { readLocal, updateLocal } from './db'
import { isNetworkFailure, isOffline, NETWORK_TIMEOUT_MS, withTimeout } from './network'

/*
 * Reservations made without a connection (028). Saved on the phone with a key (client_key), sent
 * automatically when the connection comes back. The key makes the send happen once only: if the
 * phone sends twice (answer lost, two tabs), the server returns the first reservation.
 * Only the citizen's own request is kept here (their name and phone, already remembered on this
 * device by the form), nothing of a pharmacy.
 */

/** Past this, the citizen is asked before the request is sent (the need may have passed). */
export const PENDING_CONFIRM_AFTER_MS = 60 * 60 * 1000

export type PendingReservation = {
  key: string
  input: NewReservation
  pharmacy: { id: string; name: string; phone: string | null }
  medicine: { id: string; name: string; form: string | null }
  /** When it was saved (ms). */
  createdAt: number
  /** The citizen said yes to sending it although it is old. */
  confirmed: boolean
  /** waiting: sent when possible. failed: the server refused it (error = the reason). */
  state: 'waiting' | 'failed'
  error?: ReservationErrorCode | 'unknown'
}

/** Pending request whose turn has come but that is older than an hour: ask first. */
export function needsConfirmation(p: PendingReservation, now = Date.now()): boolean {
  return p.state === 'waiting' && !p.confirmed && now - p.createdAt > PENDING_CONFIRM_AFTER_MS
}

const KEY = 'outbox'
const listeners = new Set<() => void>()
const notify = () => listeners.forEach((l) => l())

/** Calls `onChange` each time the list of pending requests changes, or one is sent. */
export function subscribeOutbox(onChange: () => void): () => void {
  listeners.add(onChange)
  return () => listeners.delete(onChange)
}

/** Requests saved on this phone and not sent yet (oldest first). */
export async function getPendingReservations(): Promise<PendingReservation[]> {
  return (await readLocal<PendingReservation[]>(KEY)) ?? []
}

async function change(edit: (list: PendingReservation[]) => PendingReservation[]): Promise<void> {
  await updateLocal<PendingReservation[]>(KEY, (list) => edit(list ?? []))
  notify()
}

function newKey(): string {
  return crypto.randomUUID()
}

/** Last requests sent from the queue (key → reservation), for screens waiting on them. */
const sentKeys = new Map<string, { id: string; code: string }>()
export function sentReservation(key: string): { id: string; code: string } | undefined {
  return sentKeys.get(key)
}

/**
 * Sends a reservation; without a connection (or if the connection drops while sending), saves it
 * to be sent later. queued: true = saved on the phone, not sent yet.
 */
export async function reserveOrQueue(
  input: NewReservation,
  display: Pick<PendingReservation, 'pharmacy' | 'medicine'>,
): Promise<{ queued: false; id: string; code: string } | { queued: true; key: string }> {
  const key = newKey()
  const queue = async () => {
    await change((list) => [...list, { key, input, ...display, createdAt: Date.now(), confirmed: false, state: 'waiting' }])
    return { queued: true as const, key }
  }
  if (isOffline()) return queue()
  try {
    // A weak connection that does not answer: saved too (sending it again later is safe).
    const created = await withTimeout(createReservation(input, key), NETWORK_TIMEOUT_MS * 2)
    return { queued: false, ...created }
  } catch (error) {
    // The request may have reached the server: the same key, sent again later, cannot make a second one.
    if (isNetworkFailure(error)) return queue()
    throw error
  }
}

/** The citizen confirms an old request (> 1 hour): it is sent now, or at the next connection. */
export async function confirmPendingReservation(key: string): Promise<void> {
  await change((list) => list.map((p) => (p.key === key ? { ...p, confirmed: true } : p)))
  void flushOutbox()
}

/** The citizen gives up a request that was not sent (or was refused). */
export async function discardPendingReservation(key: string): Promise<void> {
  await change((list) => list.filter((p) => p.key !== key))
}

let flushing: Promise<void> | null = null
let retryTimer: ReturnType<typeof setTimeout> | undefined
/** "online" can come before the network really answers: try again after this. */
const RETRY_MS = 30_000

/** Sends what can be sent. true = something is still waiting for a connection. */
async function flushNow(): Promise<boolean> {
  for (const p of await getPendingReservations()) {
    if (p.state !== 'waiting' || needsConfirmation(p)) continue
    if (isOffline()) return true
    try {
      const created = await createReservation(p.input, p.key)
      sentKeys.set(p.key, created)
      await change((list) => list.filter((x) => x.key !== p.key))
    } catch (error) {
      if (isNetworkFailure(error)) return true // still no connection: next time
      const known = error instanceof DataError && (RESERVATION_ERROR_CODES as readonly string[]).includes(error.code)
      const code = known ? ((error as DataError).code as ReservationErrorCode) : 'unknown'
      await change((list) => list.map((x) => (x.key === p.key ? { ...x, state: 'failed', error: code } : x)))
    }
  }
  return false
}

/**
 * Sends every waiting request (except old ones not confirmed), one at a time. One run at a time in
 * this tab, and across tabs when the browser has Web Locks; the key covers the rest.
 */
export function flushOutbox(): Promise<void> {
  flushing ??= (async () => {
    try {
      const waiting =
        typeof navigator !== 'undefined' && navigator.locks ? await navigator.locks.request('dawai-outbox', flushNow) : await flushNow()
      clearTimeout(retryTimer)
      // Online but no answer: try again soon (offline: the "online" event will do it).
      if (waiting && !isOffline()) retryTimer = setTimeout(() => void flushOutbox(), RETRY_MS)
    } catch (error) {
      console.warn('[offline] outbox', error)
    }
  })().finally(() => {
    flushing = null
  })
  return flushing
}
