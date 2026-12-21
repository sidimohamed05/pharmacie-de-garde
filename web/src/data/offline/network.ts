import { DataError } from '../types'

/** A weak connection can leave a request hanging: past this, the saved copy is shown. */
export const NETWORK_TIMEOUT_MS = 8000

/** True when the browser knows there is no connection (airplane mode, Chromium "Offline"). */
export function isOffline(): boolean {
  return typeof navigator !== 'undefined' && navigator.onLine === false
}

/** The request failed because of the connection (not a refusal of the server). */
export function isNetworkFailure(error: unknown): boolean {
  return isOffline() || (error instanceof DataError && error.code === 'network') || error instanceof TimeoutError
}

class TimeoutError extends Error {}

function withTimeout<T>(promise: Promise<T>, ms: number): Promise<T> {
  return new Promise<T>((resolve, reject) => {
    const timer = setTimeout(() => reject(new TimeoutError('timeout')), ms)
    promise.then(
      (value) => {
        clearTimeout(timer)
        resolve(value)
      },
      (error: unknown) => {
        clearTimeout(timer)
        reject(error)
      },
    )
  })
}

/**
 * The server's answer, or the saved copy when there is no connection (known offline, network
 * error or no answer within NETWORK_TIMEOUT_MS). No saved copy (`local` gives undefined): the
 * original error, so screens show their usual "no connection" message.
 */
export async function remoteOrLocal<T>(remote: () => Promise<T>, local: () => Promise<T | undefined>): Promise<T> {
  if (isOffline()) {
    const saved = await local()
    if (saved !== undefined) return saved
    throw new DataError('network')
  }
  try {
    return await withTimeout(remote(), NETWORK_TIMEOUT_MS)
  } catch (error) {
    if (!isNetworkFailure(error)) throw error
    const saved = await local()
    if (saved !== undefined) return saved
    throw error instanceof DataError ? error : new DataError('network', error)
  }
}
