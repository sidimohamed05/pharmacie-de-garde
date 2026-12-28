import { saleDeviceToken } from '../../lib/saleDevice'
import type { SaleLocationRule } from '../../lib/saleLocation'
import { client } from '../client'
import { getSaleLocationRule } from '../saleLocation'
import { getSaleCosts, getSaleSettings, getSellCatalog, sellCart, type CartResult, type CartSale, type SaleSettings, type SellItem } from '../sales'
import { DataError } from '../types'
import { readLocal, updateLocal } from './db'
import { isNetworkFailure, isOffline, NETWORK_TIMEOUT_MS, withTimeout } from './network'

/*
 * Selling without a connection (050). The phone keeps a copy of the pharmacy's selling list (for the signed-in
 * member only, erased on sign-out) and the sales not sent yet. A sale is sent once: its key is the ticket's id.
 */

/** location: absent in a copy saved before 059. costs (076): absent when they could not be read. */
export type SellData = { items: SellItem[]; settings: SaleSettings; location?: SaleLocationRule; costs?: Record<string, number>; savedAt: number; offline: boolean }
type Saved = Record<string, { userId: string; items: SellItem[]; settings: SaleSettings; location?: SaleLocationRule; costs?: Record<string, number>; savedAt: number }>

export type PendingSale = {
  sale: CartSale
  userId: string
  soldAt: string
  total: number
  /** What the seller sees while it waits. */
  lines: { name: string; quantity: number }[]
  state: 'waiting' | 'failed'
  error?: string
}

const DATA_KEY = 'sell'
const QUEUE_KEY = 'sales-outbox'
const listeners = new Set<() => void>()

export function subscribeSales(onChange: () => void): () => void {
  listeners.add(onChange)
  return () => listeners.delete(onChange)
}

async function userId(): Promise<string | null> {
  const { data } = await client().auth.getSession()
  return data.session?.user.id ?? storedUserId()
}

/** Offline with an expired token the client gives no session: the id it still keeps on the device. */
function storedUserId(): string | null {
  try {
    const key = Object.keys(localStorage).find((k) => k.startsWith('sb-') && k.endsWith('-auth-token'))
    return key ? ((JSON.parse(localStorage.getItem(key) ?? 'null') as { user?: { id?: string } } | null)?.user?.id ?? null) : null
  } catch {
    return null
  }
}

async function queue(): Promise<PendingSale[]> {
  return (await readLocal<PendingSale[]>(QUEUE_KEY)) ?? []
}

async function change(edit: (list: PendingSale[]) => PendingSale[]): Promise<void> {
  await updateLocal<PendingSale[]>(QUEUE_KEY, (list) => edit(list ?? []))
  listeners.forEach((l) => l())
}

/** This member's sales of this pharmacy still on the phone, oldest first. */
export async function getPendingSales(pharmacyId: string): Promise<PendingSale[]> {
  const uid = await userId()
  return (await queue()).filter((p) => p.userId === uid && p.sale.pharmacyId === pharmacyId)
}

/** The boxes of the unsent sales are already gone from the shelf. */
async function withoutPending(pharmacyId: string, items: SellItem[]): Promise<SellItem[]> {
  const sold = new Map<string, number>()
  for (const p of await getPendingSales(pharmacyId))
    for (const i of p.sale.items) sold.set(i.medicine_id, (sold.get(i.medicine_id) ?? 0) + i.quantity)
  return sold.size === 0 ? items : items.map((i) => ({ ...i, quantity: Math.max(0, i.quantity - (sold.get(i.medicine_id) ?? 0)) }))
}

/** The selling list and rules: from the server, or the phone's copy without a connection. */
export async function getSellData(pharmacyId: string): Promise<SellData> {
  const uid = await userId()
  const saved = async (cause: unknown): Promise<SellData> => {
    const entry = (await readLocal<Saved>(DATA_KEY))?.[pharmacyId]
    if (!entry || entry.userId !== uid) throw cause instanceof DataError ? cause : new DataError('network', cause)
    return { ...entry, items: await withoutPending(pharmacyId, entry.items), offline: true }
  }
  if (isOffline()) return saved(new DataError('network'))
  try {
    const [items, settings, location, costs] = await withTimeout(
      // The purchase prices are only shown: a failure to read them never stops the selling.
      Promise.all([getSellCatalog(pharmacyId), getSaleSettings(pharmacyId), getSaleLocationRule(pharmacyId, saleDeviceToken()), getSaleCosts(pharmacyId).catch(() => undefined)]),
      NETWORK_TIMEOUT_MS * 2,
    )
    const savedAt = Date.now()
    if (uid) await updateLocal<Saved>(DATA_KEY, (all) => ({ ...all, [pharmacyId]: { userId: uid, items, settings, location, costs, savedAt } }))
    return { items: await withoutPending(pharmacyId, items), settings, location, costs, savedAt, offline: false }
  } catch (error) {
    if (!isNetworkFailure(error)) throw error
    return saved(error)
  }
}

/** Sells, or keeps the sale on the phone when there is no connection (sent when it comes back). */
export async function sellOrQueue(
  sale: CartSale,
  display: Pick<PendingSale, 'total' | 'lines'>,
): Promise<{ queued: false; result: CartResult } | { queued: true }> {
  const keep = async () => {
    const uid = await userId()
    if (!uid) throw new DataError('network')
    await change((list) => [...list, { sale, userId: uid, soldAt: new Date().toISOString(), ...display, state: 'waiting' }])
    return { queued: true as const }
  }
  if (isOffline()) return keep()
  try {
    return { queued: false, result: await withTimeout(sellCart(sale), NETWORK_TIMEOUT_MS * 2) }
  } catch (error) {
    // It may have reached the server: sent again with the same key, it is recorded once.
    if (isNetworkFailure(error)) return keep()
    throw error
  }
}

/** A refused sale is tried again (after the stock or the rule was corrected). */
export async function retrySale(key: string): Promise<void> {
  await change((list) => list.map((p) => (p.sale.key === key ? { ...p, state: 'waiting', error: undefined } : p)))
  await flushSales()
}

export async function discardSale(key: string): Promise<void> {
  await change((list) => list.filter((p) => p.sale.key !== key))
}

async function flushNow(): Promise<void> {
  const uid = await userId()
  for (const p of await queue()) {
    // The server records the seller as the signed-in account: each member sends his own.
    if (p.state !== 'waiting' || p.userId !== uid) continue
    if (isOffline()) return
    try {
      await sellCart(p.sale, p.soldAt)
      await change((list) => list.filter((x) => x.sale.key !== p.sale.key))
    } catch (error) {
      if (isNetworkFailure(error) || !(error instanceof DataError) || error.code !== 'rejected') return // next time
      await change((list) => list.map((x) => (x.sale.key === p.sale.key ? { ...x, state: 'failed', error: error.message } : x)))
    }
  }
}

let flushing: Promise<void> | null = null

export function flushSales(): Promise<void> {
  flushing ??= (async () => {
    try {
      if (typeof navigator !== 'undefined' && navigator.locks) await navigator.locks.request('dawai-sales', flushNow)
      else await flushNow()
    } catch (error) {
      console.warn('[offline] sales', error)
    }
  })().finally(() => {
    flushing = null
  })
  return flushing
}

/** Sign-out: the copy of the pharmacy's stock leaves the phone (unsent sales stay: they are money taken). */
export async function forgetSellData(): Promise<void> {
  await updateLocal<Saved>(DATA_KEY, () => ({}))
}
