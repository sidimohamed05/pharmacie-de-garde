import { client, fail, failServer, subscribeTable } from './client'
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

const PAGE = 1000 // the API never returns more rows at once

/** Reads every page of a list (an import can bring thousands of medicines). */
async function allPages<T>(scope: string, page: (from: number, to: number) => PromiseLike<{ data: unknown; error: unknown }>): Promise<T[]> {
  const all: T[] = []
  for (;;) {
    const { data, error } = await page(all.length, all.length + PAGE - 1)
    if (error) fail(scope, error)
    const rows = (data as T[] | null) ?? []
    all.push(...rows)
    if (rows.length < PAGE) return all
  }
}

/** Every medicine in the pharmacy's stock list, by name. */
export async function getStock(pharmacyId: string): Promise<StockItem[]> {
  const items = await allPages<StockItem>('getStock', (from, to) =>
    client()
      .from('inventory')
      .select('medicine_id, quantity, sale_price, medicine:medicines(id, name, dci, form, barcode, holder, source, official_price)')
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

/** Medicines at or below `threshold`, split into low (1..threshold) and out (0). */
export async function getStockAlertCounts(pharmacyId: string, threshold: number): Promise<{ low: number; out: number }> {
  const { data, error } = await client().from('inventory').select('quantity').eq('pharmacy_id', pharmacyId).lte('quantity', threshold)
  if (error) fail('getStockAlertCounts', error)
  const rows = (data as { quantity: number }[] | null) ?? []
  const out = rows.filter((r) => r.quantity <= 0).length
  return { low: rows.length - out, out }
}

/**
 * The catalog as this pharmacy sees it: the registry, and the medicines added by pharmacies (026),
 * except the ones a supervisor hid (unless this pharmacy has them). Barcodes include the pharmacy's own (imported, added by hand or linked after a scan).
 */
export function getPharmacyCatalog(pharmacyId: string): Promise<CatalogMedicine[]> {
  return allPages<CatalogMedicine>('getPharmacyCatalog', (from, to) =>
    client().rpc('pharmacy_catalog', { p_pharmacy_id: pharmacyId }).order('name').order('id').range(from, to),
  )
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
    // The first batch (034): date required by the app for any new boxes.
    ...(input.expiresOn ? { p_expires_on: input.expiresOn, p_batch_no: input.batchNo || null, p_unit_cost: input.cost ?? null } : {}),
  })
  if (error) failServer('addMedicine', error)
  return data as { id: string; name: string }
}

/*
 * Stock import (018). The file is read in the browser; only names, forms, barcodes and
 * quantities of the lines the owner reviewed are sent.
 */

export type ImportMode = 'replace' | 'add'
export type ImportCandidate = CatalogMedicine & { score: number; strong: boolean }
export type ImportMatch = {
  status: 'confirmed' | 'suggested' | 'new'
  by: 'barcode' | 'name' | 'similar' | null
  candidates: ImportCandidate[]
}

const MATCH_SIZE = 200 // rows per call: stays far below the server's time limit

/** Owner: finds each file row in the catalog (one answer per row, same order). Writes nothing. */
export async function matchImportRows(
  pharmacyId: string,
  rows: { name: string; form: string; barcode: string }[],
  onProgress?: (done: number) => void,
): Promise<ImportMatch[]> {
  const matches: ImportMatch[] = []
  for (let i = 0; i < rows.length; i += MATCH_SIZE) {
    const part = rows.slice(i, i + MATCH_SIZE).map(({ name, form, barcode }) => ({ name, form, barcode }))
    const { data, error } = await client().rpc('match_import_rows', { p_pharmacy_id: pharmacyId, p_rows: part })
    if (error) failServer('matchImportRows', error)
    matches.push(...(data as ImportMatch[]))
    onProgress?.(matches.length)
  }
  return matches
}

/** Owner: opens an import of `batches` batches. Returns its id. */
export async function startStockImport(pharmacyId: string, mode: ImportMode, fileName: string, batches: number): Promise<string> {
  const { data, error } = await client().rpc('start_stock_import', {
    p_pharmacy_id: pharmacyId,
    p_mode: mode,
    p_file_name: fileName,
    p_batches: batches,
  })
  if (error) failServer('startStockImport', error)
  return data as string
}

/** A dated part of an imported line (034): `quantity` boxes expiring on `expires_on` (YYYY-MM-DD). The rest stays undated. */
export type ImportDatedBatch = { quantity: number; expires_on: string; batch_no?: string }

/** price (MRU): null = keep the price already set, else the official price (027). */
export type ImportBatchRow = { barcode: string | null; quantity: number; price: number | null; cost?: number | null; batches?: ImportDatedBatch[] } & (
  | { medicine_id: string }
  | { name: string; dci: string | null; form: string | null }
)

/**
 * Owner: applies one batch (1-based), all or nothing. Safe to send again after a lost answer.
 * On a bad row, DataError.details = 'row N' (N-th row of the batch).
 */
export async function importStockBatch(importId: string, batch: number, rows: ImportBatchRow[]): Promise<void> {
  const { error } = await client().rpc('import_stock_batch', { p_import_id: importId, p_batch: batch, p_rows: rows })
  if (error) failServer('importStockBatch', error)
}

export type LastImport = {
  id: string
  file_name: string | null
  mode: ImportMode
  created_at: string
  undone_at: string | null
  complete: boolean
  added: number
  updated: number
  can_undo: boolean
}

/** Owner: the last import that changed the stock, or null. */
export async function getLastStockImport(pharmacyId: string): Promise<LastImport | null> {
  const { data, error } = await client().rpc('last_stock_import', { p_pharmacy_id: pharmacyId })
  if (error) failServer('getLastStockImport', error)
  return (data as LastImport | null) ?? null
}

/** Owner: takes back the last import. Sales made since then are kept. */
export async function undoStockImport(importId: string): Promise<{ restored: number; removed: number; changed_since: number }> {
  const { data, error } = await client().rpc('undo_stock_import', { p_import_id: importId })
  if (error) failServer('undoStockImport', error)
  return data as { restored: number; removed: number; changed_since: number }
}

/** Owner: columns already confirmed for this pharmacy's files (header signature → column of each role). */
export async function getImportLayouts(pharmacyId: string): Promise<Record<string, Record<string, number>>> {
  const { data, error } = await client().rpc('get_import_layouts', { p_pharmacy_id: pharmacyId })
  if (error) failServer('getImportLayouts', error)
  return (data as Record<string, Record<string, number>> | null) ?? {}
}

export async function saveImportLayout(pharmacyId: string, signature: string, columns: Record<string, number>): Promise<void> {
  const { error } = await client().rpc('save_import_layout', { p_pharmacy_id: pharmacyId, p_signature: signature, p_columns: columns })
  if (error) failServer('saveImportLayout', error)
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
  const { data, error } = await client().rpc('stock_expiry_summary', { p_pharmacy_id: pharmacyId })
  if (error) failServer('getStockExpirySummary', error)
  return new Map(((data as ExpirySummary[] | null) ?? []).map((row) => [row.medicine_id, row]))
}

/** Expired batches and those expiring within `months` (1 to 12), by date. */
export async function getExpiringBatches(pharmacyId: string, months = 3): Promise<ExpiringBatch[]> {
  const { data, error } = await client().rpc('expiring_batches', { p_pharmacy_id: pharmacyId, p_months: months })
  if (error) failServer('getExpiringBatches', error)
  return (data as ExpiringBatch[] | null) ?? []
}

/**
 * Any active member (036): receives a batch (adds it to the stock list if needed). `expiresOn`: YYYY-MM-DD,
 * required, not in the past. `cost` = purchase price of one box (optional); a worker may set `price` too (043); a viewer cannot (not_writer).
 * Errors: expiry_required, expiry_in_past, invalid_expiry, invalid_batch_no, invalid_quantity, invalid_price, invalid_cost.
 * Returns the new total quantity.
 */
export async function addStockBatch(
  pharmacyId: string,
  medicineId: string,
  input: { quantity: number; expiresOn: string; batchNo?: string; price?: number; cost?: number },
): Promise<number> {
  const { data, error } = await client().rpc('add_stock_batch', {
    p_pharmacy_id: pharmacyId,
    p_medicine_id: medicineId,
    p_quantity: input.quantity,
    p_expires_on: input.expiresOn,
    p_batch_no: input.batchNo || null,
    p_sale_price: input.price ?? null,
    p_unit_cost: input.cost ?? null,
  })
  if (error) failServer('addStockBatch', error)
  return (data as { quantity: number }).quantity
}

/** Owner: throws a batch away (an expired one, usually). The boxes leave the stock. Returns the new total quantity. */
export async function discardBatch(pharmacyId: string, batchId: number): Promise<number> {
  const { data, error } = await client().rpc('discard_batch', { p_pharmacy_id: pharmacyId, p_batch_id: batchId })
  if (error) failServer('discardBatch', error)
  return data as number
}
