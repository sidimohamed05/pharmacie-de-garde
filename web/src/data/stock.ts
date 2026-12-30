import { client, fail, failServer, subscribeTable } from './client'
import { readAllPages, type PageRequest } from './pages'
import type { MedicineSource, Unsubscribe } from './types'

/*
 * Pharmacist side: the pharmacy's stock (private to its members), selling, the catalog.
 * Quantities are read here only: the citizen side never receives them.
 */

export type CatalogMedicine = {
  id: string
  name: string
  dci: string | null
  form: string | null
  barcode: string | null
  holder?: string | null
  /** 'pharmacy': added by a pharmacy, not in the national registry (026). */
  source?: MedicineSource
  /** Official price of the national registry (MRU), from the pharmacy's catalog (027). */
  official_price?: number | null
}
/** sale_price: the pharmacy's own price (MRU, 027), null until the owner sets it. Never shown to citizens. */
export type StockItem = { medicine_id: string; quantity: number; sale_price: number | null; medicine: CatalogMedicine }

const byName = (a: CatalogMedicine, b: CatalogMedicine) => a.name.localeCompare(b.name) || (a.form ?? '').localeCompare(b.form ?? '')

/** Reads every page of a list (an import can bring thousands of medicines). */
const allPages = <T>(scope: string, page: PageRequest): Promise<T[]> => readAllPages<T>(page, (error) => fail(scope, error))

/** Every medicine in the pharmacy's stock list, by name. */
export async function getStock(pharmacyId: string): Promise<StockItem[]> {
  const items = await allPages<StockItem>('getStock', (from, to, withCount) =>
    client()
      .from('inventory')
      .select('medicine_id, quantity, sale_price, medicine:medicines(id, name, dci, form, barcode, holder, source, official_price)', withCount ? { count: 'exact' } : {})
      .eq('pharmacy_id', pharmacyId)
      .order('medicine_id')
      .range(from, to),
  )
  return items.sort((a, b) => byName(a.medicine, b.medicine))
}

/** Every stock change of the pharmacy (a sale, another device, an import row). */
export function subscribeStock(pharmacyId: string, onChange: () => void): Unsubscribe {
  return subscribeTable(`stock-${pharmacyId}`, 'inventory', `pharmacy_id=eq.${pharmacyId}`, onChange)
}

/**
 * Medicines at or below `threshold`, split into low (1..threshold) and out (0).
 * Counted by the server (head request, no row sent): a list read would stop at 1000.
 */
export async function getStockAlertCounts(pharmacyId: string, threshold: number): Promise<{ low: number; out: number }> {
  const count = () => client().from('inventory').select('medicine_id', { count: 'exact', head: true }).eq('pharmacy_id', pharmacyId)
  const [low, out] = await Promise.all([count().gt('quantity', 0).lte('quantity', threshold), count().lte('quantity', 0)])
  const error = low.error ?? out.error
  if (error) fail('getStockAlertCounts', error)
  return { low: low.count ?? 0, out: out.count ?? 0 }
}

/**
 * The catalog as this pharmacy sees it: the registry, and the medicines added by pharmacies (026),
 * except the ones a supervisor hid (unless this pharmacy has them). Barcodes include the pharmacy's own (imported, added by hand or linked after a scan).
 */
export async function getPharmacyCatalog(pharmacyId: string): Promise<CatalogMedicine[]> {
  const epoch = cacheEpoch
  const list = await allPages<CatalogMedicine>('getPharmacyCatalog', (from, to, withCount) =>
    client()
      .rpc('pharmacy_catalog', { p_pharmacy_id: pharmacyId }, withCount ? { count: 'exact' } : {})
      .order('name')
      .order('id')
      .range(from, to),
  )
  if (epoch === cacheEpoch) catalogs.set(pharmacyId, list) // not after a sign-out
  return list
}

/*
 * The last catalog read of each pharmacy, in memory only: a screen opened again shows it at once while it
 * reads the fresh one (always: nothing is skipped, so it cannot stay stale). Forgotten on sign-out.
 */
const catalogs = new Map<string, CatalogMedicine[]>()
let cacheEpoch = 0

export function peekPharmacyCatalog(pharmacyId: string): CatalogMedicine[] {
  return catalogs.get(pharmacyId) ?? []
}

/** What the stock screen showed last, in memory only: shown at once on the next visit, while it is read again. */
export type StockSnapshot = { items: StockItem[]; summary: Map<string, ExpirySummary>; costs: Map<string, number>; unnamed: Set<string> }
const snapshots = new Map<string, StockSnapshot>()

/** `key` names who is looking at which pharmacy with which rights: one never sees what was kept for another. */
export function peekStockSnapshot(key: string): StockSnapshot | undefined {
  return snapshots.get(key)
}

/** For one screen: keeps what it shows, as long as nobody has signed out since it opened. */
export function stockSnapshotKeeper(key: string): (snapshot: StockSnapshot) => void {
  const epoch = cacheEpoch
  return (snapshot) => {
    if (epoch === cacheEpoch) snapshots.set(key, snapshot)
  }
}

/** Sign-out: nothing of a pharmacy stays in memory. */
export function forgetStockCache(): void {
  cacheEpoch += 1
  catalogs.clear()
  snapshots.clear()
}

/** Medicine with this exact barcode, shared or known to this pharmacy only. Null = unknown. */
export async function getMedicineByBarcode(pharmacyId: string, code: string): Promise<CatalogMedicine | null> {
  const { data, error } = await client().rpc('find_pharmacy_medicine', { p_pharmacy_id: pharmacyId, p_barcode: code })
  if (error) failServer('getMedicineByBarcode', error)
  return (data as CatalogMedicine | null) ?? null
}

/** Quantity of one medicine in the pharmacy, or null when it is not in the stock list. */
export async function getStockQuantity(pharmacyId: string, medicineId: string): Promise<number | null> {
  const { data, error } = await client().from('inventory').select('quantity').eq('pharmacy_id', pharmacyId).eq('medicine_id', medicineId).maybeSingle()
  if (error) fail('getStockQuantity', error)
  return data ? (data.quantity as number) : null
}

/** Owner: +/- boxes. Returns the new quantity. */
export async function adjustStock(pharmacyId: string, medicineId: string, delta: number): Promise<number> {
  const { data, error } = await client().rpc('adjust_stock', { p_pharmacy_id: pharmacyId, p_medicine_id: medicineId, p_delta: delta })
  if (error) failServer('adjustStock', error)
  return data as number
}

/**
 * Owner: sets the quantity (adds the medicine to the list if needed). Returns it.
 * `salePrice` (MRU): sets the price too; left out, the price already set is kept (027).
 */
export async function setStock(pharmacyId: string, medicineId: string, quantity: number, salePrice?: number): Promise<number> {
  const { data, error } = await client().rpc('set_stock', {
    p_pharmacy_id: pharmacyId,
    p_medicine_id: medicineId,
    p_quantity: quantity,
    ...(salePrice === undefined ? {} : { p_sale_price: salePrice }),
  })
  if (error) failServer('setStock', error)
  return data as number
}

/** Owner: the sale price (MRU) of a medicine already in the stock list (027). invalid_price, not_in_stock_list. */
export async function setSalePrice(pharmacyId: string, medicineId: string, price: number): Promise<number> {
  const { data, error } = await client().rpc('set_sale_price', { p_pharmacy_id: pharmacyId, p_medicine_id: medicineId, p_sale_price: price })
  if (error) failServer('setSalePrice', error)
  return Number(data)
}

/** Owner: takes the medicine out of the stock list. */
export async function removeFromStock(pharmacyId: string, medicineId: string): Promise<void> {
  const { error } = await client().rpc('remove_from_stock', { p_pharmacy_id: pharmacyId, p_medicine_id: medicineId })
  if (error) failServer('removeFromStock', error)
}

export type SimilarMedicine = CatalogMedicine & { source: MedicineSource; in_stock: boolean; score: number }

/**
 * Owner: « Did you mean…? » before creating a medicine (026). Registry and pharmacy medicines close to
 * this name (typing errors, strength, form), closest first, at most 8. Empty: nothing close.
 */
export async function findSimilarMedicines(pharmacyId: string, name: string, form: string): Promise<SimilarMedicine[]> {
  const { data, error } = await client().rpc('similar_medicines', { p_pharmacy_id: pharmacyId, p_name: name, p_form: form })
  if (error) failServer('findSimilarMedicines', error)
  return (data as SimilarMedicine[] | null) ?? []
}

/**
 * Owner: new catalog medicine + its quantity here. Shown to citizens at once, with « not in the
 * national registry » (026). At most 50 a day per pharmacy (daily_limit_reached).
 */
export async function addMedicine(
  pharmacyId: string,
  input: { name: string; dci: string; form: string; barcode: string; quantity: number; price: number; expiresOn?: string; batchNo?: string; cost?: number },
): Promise<{ id: string; name: string }> {
  const { data, error } = await client().rpc('add_medicine', {
    p_pharmacy_id: pharmacyId,
    p_name: input.name,
    p_dci: input.dci,
    p_form: input.form,
    p_barcode: input.barcode,
    p_quantity: input.quantity,
    p_sale_price: input.price,
    // The expiry date is optional (049); without one, only the purchase price is kept.
    p_expires_on: input.expiresOn || null,
    p_batch_no: input.batchNo || null,
    p_unit_cost: input.cost ?? null,
  })
  if (error) failServer('addMedicine', error)
  return data as { id: string; name: string }
}

/** Any member: sells boxes (stock − n, atomic; recorded with the unit price of the moment, 027). Returns the quantity left. */
export async function sellMedicine(pharmacyId: string, medicineId: string, quantity: number): Promise<{ quantity: number }> {
  const { data, error } = await client().rpc('sell_medicine', { p_pharmacy_id: pharmacyId, p_medicine_id: medicineId, p_quantity: quantity })
  if (error) failServer('sellMedicine', error)
  return data as { quantity: number }
}

/** Owner: gives a scanned barcode to a catalog medicine that has none. */
export async function linkBarcode(pharmacyId: string, medicineId: string, barcode: string): Promise<void> {
  const { error } = await client().rpc('link_barcode', { p_pharmacy_id: pharmacyId, p_medicine_id: medicineId, p_barcode: barcode })
  if (error) failServer('linkBarcode', error)
}

/*
 * Expiry dates, by batch (034). The quantity of a medicine stays the total; what is not in a dated
 * batch is "undated" (every medicine added before 034 is). Selling takes the batch that expires first.
 * An expired batch is never sold and citizens do not see it as available.
 */

export type BatchState = 'expired' | 'soon' | 'ok'
/** unit_cost: purchase price of one box; only the owner receives it (036), null for anyone else or when unknown. */
export type StockBatch = { id: number; quantity: number; expires_on: string; batch_no: string | null; state: BatchState; unit_cost: number | null }
/** Per medicine, boxes in dated batches: expired, expiring within 3 months, all dated; the nearest date not yet passed. */
export type ExpirySummary = { medicine_id: string; expired: number; soon: number; dated: number; next_expiry: string | null }
export type ExpiringBatch = StockBatch & { medicine_id: string; name: string; form: string | null; state: 'expired' | 'soon' }

/** The dated batches of one medicine, the one that expires first on top. */
export async function getMedicineBatches(pharmacyId: string, medicineId: string): Promise<StockBatch[]> {
  const { data, error } = await client().rpc('medicine_batches', { p_pharmacy_id: pharmacyId, p_medicine_id: medicineId })
  if (error) failServer('getMedicineBatches', error)
  return (data as StockBatch[] | null) ?? []
}

/** Medicines that have dated batches, by medicine id (the others are entirely undated). */
export async function getStockExpirySummary(pharmacyId: string): Promise<Map<string, ExpirySummary>> {
  const rows = await readAllPages<ExpirySummary>(
    (from, to, withCount) =>
      client()
        .rpc('stock_expiry_summary', { p_pharmacy_id: pharmacyId }, withCount ? { count: 'exact' } : {})
        .order('medicine_id')
        .range(from, to),
    (error) => failServer('getStockExpirySummary', error),
  )
  return new Map(rows.map((row) => [row.medicine_id, row]))
}

/** Expired batches and those expiring within `months` (1 to 12), by date. */
export async function getExpiringBatches(pharmacyId: string, months = 3): Promise<ExpiringBatch[]> {
  return readAllPages<ExpiringBatch>(
    (from, to, withCount) =>
      client()
        .rpc('expiring_batches', { p_pharmacy_id: pharmacyId, p_months: months }, withCount ? { count: 'exact' } : {})
        .order('expires_on')
        .order('id')
        .range(from, to),
    (error) => failServer('getExpiringBatches', error),
  )
}

/** How many of those batches are expired / expiring soon, counted by the server (one row is read, not the list). */
export async function getExpiringCounts(pharmacyId: string, months = 3): Promise<{ expired: number; soon: number }> {
  const count = (state: 'expired' | 'soon') =>
    client().rpc('expiring_batches', { p_pharmacy_id: pharmacyId, p_months: months }, { count: 'exact' }).eq('state', state).limit(1)
  const [expired, soon] = await Promise.all([count('expired'), count('soon')])
  const error = expired.error ?? soon.error
  if (error) failServer('getExpiringCounts', error)
  return { expired: expired.count ?? 0, soon: soon.count ?? 0 }
}

/**
 * Any active member (036): receives a batch (adds it to the stock list if needed). `expiresOn`: YYYY-MM-DD,
 * optional (049), not in the past. `cost` = purchase price of one box (optional); a worker may set `price` too (043); a viewer cannot (not_writer).
 * Errors: expiry_in_past, invalid_expiry, invalid_batch_no, invalid_quantity, invalid_price, invalid_cost.
 * Returns the new total quantity.
 */
export async function addStockBatch(
  pharmacyId: string,
  medicineId: string,
  input: { quantity: number; expiresOn?: string; batchNo?: string; price?: number; cost?: number },
): Promise<number> {
  const { data, error } = await client().rpc('add_stock_batch', {
    p_pharmacy_id: pharmacyId,
    p_medicine_id: medicineId,
    p_quantity: input.quantity,
    p_expires_on: input.expiresOn || null,
    p_batch_no: input.batchNo || null,
    p_sale_price: input.price ?? null,
    p_unit_cost: input.cost ?? null,
  })
  if (error) failServer('addStockBatch', error)
  return (data as { quantity: number }).quantity
}

/**
 * Any writing member (049): gives a date to boxes already in stock that have none (the date may be past: the box says
 * what it says). Errors: invalid_expiry, invalid_quantity (more than the undated boxes), invalid_batch_no, not_writer.
 */
export async function dateStockBoxes(pharmacyId: string, medicineId: string, input: { quantity: number; expiresOn: string; batchNo?: string }): Promise<void> {
  const { error } = await client().rpc('date_stock_boxes', {
    p_pharmacy_id: pharmacyId,
    p_medicine_id: medicineId,
    p_quantity: input.quantity,
    p_expires_on: input.expiresOn,
    p_batch_no: input.batchNo || null,
  })
  if (error) failServer('dateStockBoxes', error)
}

/** Purchase price of one box per medicine (049). Empty for a worker. */
export async function getStockCosts(pharmacyId: string): Promise<Map<string, number>> {
  const rows = await allPages<{ medicine_id: string; unit_cost: number }>('getStockCosts', (from, to, withCount) =>
    client().rpc('stock_costs', { p_pharmacy_id: pharmacyId }, withCount ? { count: 'exact' } : {}).range(from, to),
  )
  return new Map(rows.map((r) => [r.medicine_id, r.unit_cost]))
}

/** Owner: throws a batch away (an expired one, usually). The boxes leave the stock. Returns the new total quantity. */
export async function discardBatch(pharmacyId: string, batchId: number): Promise<number> {
  const { data, error } = await client().rpc('discard_batch', { p_pharmacy_id: pharmacyId, p_batch_id: batchId })
  if (error) failServer('discardBatch', error)
  return data as number
}

/** Medicine ids of the pharmacy's items that still wait for a name (051): kept and sold, hidden from citizens. */
export async function getUnnamedItems(pharmacyId: string): Promise<Set<string>> {
  const { data, error } = await client().rpc('stock_unnamed', { p_pharmacy_id: pharmacyId })
  if (error) failServer('getUnnamedItems', error)
  return new Set((data as string[] | null) ?? [])
}

/** Owner / co-owner: names an unnamed item. Returns the name kept. Errors: invalid_name, item_not_found, not_owner. */
export async function nameItem(pharmacyId: string, medicineId: string, name: string): Promise<string> {
  const { data, error } = await client().rpc('name_item', { p_pharmacy_id: pharmacyId, p_medicine_id: medicineId, p_name: name })
  if (error) failServer('nameItem', error)
  return data as string
}

/** 070: one line of the « expired / out of stock » file: a dated batch, or a medicine with no box left. */
export type StockAlertRow = {
  medicine_id: string
  name: string
  form: string | null
  barcode: string | null
  /** Boxes of the medicine in stock. */
  quantity: number
  /** null for a medicine that ran out. */
  batch_quantity: number | null
  expires_on: string | null
  batch_no: string | null
  status: 'expired' | 'soon' | 'out'
  /** From the approved purchase invoices; null when the boxes were typed by hand. */
  supplier: string | null
}

/** Any member: expired batches, those expiring within 3 months, and medicines that ran out. Errors: not_member, subscription_inactive. */
export async function getStockAlertExport(pharmacyId: string): Promise<StockAlertRow[]> {
  const { data, error } = await client().rpc('stock_alert_export', { p_pharmacy_id: pharmacyId })
  if (error) failServer('getStockAlertExport', error)
  return (data as StockAlertRow[] | null) ?? []
}

// ---------------------------------------------------------------------------- withdrawals without a sale (084)

export const WITHDRAW_REASONS = ['owner_withdrawal', 'personal_use'] as const
export type WithdrawReason = (typeof WITHDRAW_REASONS)[number]

export type StockWithdrawal = {
  id: string
  medicine_id: string
  name: string
  form: string | null
  quantity: number
  reason: WithdrawReason
  note: string | null
  at: string
  by: string | null
}

/**
 * Owner / co-owner: boxes leave the stock without a sale. Returns the quantity left. Errors: not_owner,
 * reason_required, invalid_quantity, not_in_stock_list, insufficient_stock.
 */
export async function withdrawStock(
  pharmacyId: string,
  input: { key: string; medicineId: string; quantity: number; reason: WithdrawReason; note?: string },
): Promise<number> {
  const { data, error } = await client().rpc('withdraw_stock', {
    p_pharmacy_id: pharmacyId,
    p_key: input.key,
    p_medicine_id: input.medicineId,
    p_quantity: input.quantity,
    p_reason: input.reason,
    p_note: input.note || null,
  })
  if (error) failServer('withdrawStock', error)
  return data as number
}

/** Owner, co-owner, viewer. Newest first. */
export async function getStockWithdrawals(pharmacyId: string, limit = 100): Promise<{ total_count: number; rows: StockWithdrawal[] }> {
  const { data, error } = await client().rpc('list_stock_withdrawals', { p_pharmacy_id: pharmacyId, p_limit: limit, p_offset: 0 })
  if (error) failServer('getStockWithdrawals', error)
  return data as { total_count: number; rows: StockWithdrawal[] }
}
