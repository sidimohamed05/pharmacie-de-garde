import { client, fail, failServer, subscribeTable } from './client'
import type { Unsubscribe } from './types'

/*
 * Pharmacist side: the pharmacy's stock (private to its members), selling, the catalog.
 * Quantities are read here only: the citizen side never receives them.
 */

export type CatalogMedicine = { id: string; name: string; dci: string | null; form: string | null; barcode: string | null }
export type StockItem = { medicine_id: string; quantity: number; medicine: CatalogMedicine }

const byName = (a: CatalogMedicine, b: CatalogMedicine) => a.name.localeCompare(b.name) || (a.form ?? '').localeCompare(b.form ?? '')

/** Every medicine in the pharmacy's stock list, by name. */
export async function getStock(pharmacyId: string): Promise<StockItem[]> {
  const { data, error } = await client()
    .from('inventory')
    .select('medicine_id, quantity, medicine:medicines(id, name, dci, form, barcode)')
    .eq('pharmacy_id', pharmacyId)
  if (error) fail('getStock', error)
  return ((data as unknown as StockItem[] | null) ?? []).sort((a, b) => byName(a.medicine, b.medicine))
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

/** The shared catalog with barcodes (pharmacist screens). */
export async function getCatalogWithBarcodes(limit = 2000): Promise<CatalogMedicine[]> {
  const { data, error } = await client().from('medicines').select('id, name, dci, form, barcode').order('name').limit(limit)
  if (error) fail('getCatalogWithBarcodes', error)
  return (data as CatalogMedicine[] | null) ?? []
}

/** Catalog medicines that have no barcode yet (to link a scanned one). */
export async function getMedicinesWithoutBarcode(): Promise<CatalogMedicine[]> {
  const { data, error } = await client().from('medicines').select('id, name, dci, form, barcode').is('barcode', null).order('name').limit(5000)
  if (error) fail('getMedicinesWithoutBarcode', error)
  return (data as CatalogMedicine[] | null) ?? []
}

/** Medicine with this exact barcode, or null. */
export async function getMedicineByBarcode(code: string): Promise<CatalogMedicine | null> {
  const { data, error } = await client().from('medicines').select('id, name, dci, form, barcode').eq('barcode', code).maybeSingle()
  if (error) fail('getMedicineByBarcode', error)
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

/** Owner: sets the quantity (adds the medicine to the list if needed). Returns it. */
export async function setStock(pharmacyId: string, medicineId: string, quantity: number): Promise<number> {
  const { data, error } = await client().rpc('set_stock', { p_pharmacy_id: pharmacyId, p_medicine_id: medicineId, p_quantity: quantity })
  if (error) failServer('setStock', error)
  return data as number
}

/** Owner: takes the medicine out of the stock list. */
export async function removeFromStock(pharmacyId: string, medicineId: string): Promise<void> {
  const { error } = await client().rpc('remove_from_stock', { p_pharmacy_id: pharmacyId, p_medicine_id: medicineId })
  if (error) failServer('removeFromStock', error)
}

/** Owner: new catalog medicine + its quantity here. */
export async function addMedicine(
  pharmacyId: string,
  input: { name: string; dci: string; form: string; barcode: string; quantity: number },
): Promise<{ id: string; name: string }> {
  const { data, error } = await client().rpc('add_medicine', {
    p_pharmacy_id: pharmacyId,
    p_name: input.name,
    p_dci: input.dci,
    p_form: input.form,
    p_barcode: input.barcode,
    p_quantity: input.quantity,
  })
  if (error) failServer('addMedicine', error)
  return data as { id: string; name: string }
}

export type ImportRow = { name: string; dci: string | null; form: string | null; barcode: string | null; quantity: number | null }

/** Owner: imports a file (009). On a bad row, DataError.details = 'row N' (N-th row sent). */
export async function bulkImportStock(pharmacyId: string, mode: 'replace' | 'add', rows: ImportRow[]): Promise<{ imported: number }> {
  const { data, error } = await client().rpc('bulk_import_stock', { p_pharmacy_id: pharmacyId, p_mode: mode, p_rows: rows })
  if (error) failServer('bulkImportStock', error)
  return data as { imported: number }
}

/** Any member: sells boxes (stock − n, atomic). Returns the quantity left. */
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
