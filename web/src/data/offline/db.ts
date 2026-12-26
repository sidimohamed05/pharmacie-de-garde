import { createStore, get, set, type UseStore } from 'idb-keyval'

/*
 * Local copy of PUBLIC citizen data (IndexedDB, same on the site and in the Android app), and, for a signed-in
 * pharmacy member only, what selling without a connection needs (sales.ts, 050). The citizen copy holds only what any visitor
 * can already read (national registry, pharmacies, opening hours, last level seen, the citizen's
 * own reservations waiting to be sent).
 * IndexedDB can be missing or refused (private mode, storage full): every call here fails silently
 * and the app simply works as before, online only.
 */

let store: UseStore | null | undefined

function db(): UseStore | null {
  if (store !== undefined) return store
  try {
    store = typeof indexedDB === 'undefined' ? null : createStore('dawai-offline', 'kv')
  } catch {
    store = null
  }
  return store
}

/** Bump when the shape of a stored value changes: old values are then ignored. */
const PREFIX = 'v1:'

export async function readLocal<T>(key: string): Promise<T | undefined> {
  const s = db()
  if (!s) return undefined
  try {
    return await get<T>(PREFIX + key, s)
  } catch (error) {
    console.warn('[offline] read', key, error)
    return undefined
  }
}

export async function writeLocal<T>(key: string, value: T): Promise<void> {
  const s = db()
  if (!s) return
  try {
    await set(PREFIX + key, value, s)
  } catch (error) {
    console.warn('[offline] write', key, error)
  }
}

/**
 * Read-modify-write of one key, one at a time per key: two screens saving levels at once
 * cannot overwrite each other.
 */
const queues = new Map<string, Promise<unknown>>()
export function updateLocal<T>(key: string, change: (value: T | undefined) => T): Promise<void> {
  const previous = queues.get(key) ?? Promise.resolve()
  const next = previous.then(async () => writeLocal(key, change(await readLocal<T>(key))))
  const settled = next.catch(() => {})
  queues.set(key, settled)
  void settled.then(() => {
    if (queues.get(key) === settled) queues.delete(key)
  })
  return next
}
