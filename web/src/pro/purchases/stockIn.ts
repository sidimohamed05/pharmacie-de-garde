/*
 * « إدخال بضاعة »: the one screen for boxes that were bought. Every « add » that is a purchase opens it with the medicine
 * already chosen. Boxes already on the shelf (first stock, a correction) stay on the stock screen, without supplier.
 */

export type StockInStart = {
  medicineId?: string
  /** A product that is not in the list yet: created when the invoice is approved. */
  name?: string
  barcode?: string
  expiry?: string
  lot?: string
}

const keys = { medicineId: 'medicine', name: 'name', barcode: 'barcode', expiry: 'expiry', lot: 'lot' } as const

export function stockInPath(start: StockInStart = {}): string {
  const params = new URLSearchParams()
  for (const [field, key] of Object.entries(keys)) {
    const value = start[field as keyof StockInStart]?.trim()
    if (value) params.set(key, value)
  }
  const query = params.toString()
  return `/pro/purchases/new${query ? `?${query}` : ''}`
}

export function readStockInStart(params: URLSearchParams): StockInStart {
  return Object.fromEntries(Object.entries(keys).flatMap(([field, key]) => (params.get(key) ? [[field, params.get(key)!]] : [])))
}
