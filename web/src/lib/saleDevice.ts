/*
 * This device's identifier for « approved computer » (059): random, kept on the device only, sent with a sale.
 * The database keeps its fingerprint. Clearing the browser data loses it: the manager approves the device again.
 */
const KEY = 'dawai.sale-device'

export function saleDeviceToken(): string | null {
  try {
    let token = localStorage.getItem(KEY)
    if (!token) {
      token = crypto.randomUUID()
      localStorage.setItem(KEY, token)
    }
    return token
  } catch {
    return null
  }
}
