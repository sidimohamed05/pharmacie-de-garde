import { client, failServer } from './client'

/*
 * The barcode dictionary shared by every pharmacy (045): code → medicine of the national registry.
 * The server normalizes the code (GS1 / GTIN-14 / UPC-A / spaces / case); the browser sends what it read.
 * Refusals (DataError 'rejected', server key as message): invalid_barcode, medicine_not_found, barcode_official,
 * daily_limit_reached, not_member, viewer_read_only, subscription_inactive; supervisor: not_admin, barcode_not_found.
 */

export type BarcodeStatus = 'suggested' | 'confirmed' | 'disputed' | 'official'

export type BarcodeMedicine = { id: string; name: string; dci: string | null; form: string | null; holder: string | null }

/**
 * state:
 *  - official / confirmed / mine → the medicine opens at once (mine = this pharmacy pinned it, the code is not yet confirmed);
 *  - suggested → another pharmacy proposed it: ask « yes, this is it / no, another medicine »;
 *  - disputed → pharmacies pinned different medicines (candidates): ask « what is this medicine? »;
 *  - unknown → ask « what is this medicine? ».
 */
type Known = { code: string; status: BarcodeStatus; medicine: BarcodeMedicine; pharmacies: number; linked_at: string }
export type ResolvedBarcode = Known & { state: 'official' | 'confirmed' | 'mine' }
export type SuggestedBarcode = Known & { state: 'suggested' }
export type DisputedBarcode = { code: string; state: 'disputed'; status: 'disputed'; candidates: (BarcodeMedicine & { pharmacies: number })[] }
/** ask_external (058): a real article number that Open Beauty Facts has not been asked about lately. */
export type UnknownBarcode = { code: string; state: 'unknown'; ask_external?: boolean }
/** Named by an outside list (058): the BDPM of France, or Open Beauty Facts. Added only after a confirmation. */
export type ReferenceBarcode = {
  code: string
  state: 'reference'
  source: 'bdpm' | 'openbeautyfacts'
  name: string
  dci: string | null
  form: string | null
  brand: string | null
}
export type BarcodeResolution = ResolvedBarcode | SuggestedBarcode | DisputedBarcode | ReferenceBarcode | UnknownBarcode

/** True when the scanned code opens a medicine without asking anything. */
export function isResolved(r: BarcodeResolution): r is ResolvedBarcode {
  return r.state === 'official' || r.state === 'confirmed' || r.state === 'mine'
}

const LOOKUP_TIMEOUT_MS = 6000

/**
 * What is known about a scanned code, by exact number only (058): the shared dictionary, then this pharmacy's stock,
 * then the BDPM reference, then Open Beauty Facts (asked through the lookup-product function; skipped silently when
 * offline, slow or not deployed). Team members only.
 */
export async function identifyBarcode(pharmacyId: string, code: string): Promise<BarcodeResolution> {
  const first = await identify(pharmacyId, code)
  if (first.state !== 'unknown' || !first.ask_external || !navigator.onLine) return first
  try {
    const { data, error } = await client().functions.invoke<{ found: boolean }>('lookup-product', {
      body: { code: first.code },
      signal: AbortSignal.timeout(LOOKUP_TIMEOUT_MS),
    })
    if (error || !data?.found) return first
    return await identify(pharmacyId, code)
  } catch {
    return first
  }
}

async function identify(pharmacyId: string, code: string): Promise<BarcodeResolution> {
  const { data, error } = await client().rpc('identify_barcode', { p_pharmacy_id: pharmacyId, p_code: code })
  if (error) failServer('identifyBarcode', error)
  return data as BarcodeResolution
}

/**
 * Adds to the pharmacy the product a code stands for, and teaches the code to the shared dictionary. `name` null:
 * the name of the outside list (read by the server); otherwise the name the pharmacist typed.
 */
export async function addBarcodeProduct(
  pharmacyId: string,
  code: string,
  name: string | null = null,
  form: string | null = null,
): Promise<BarcodeMedicine> {
  const { data, error } = await client().rpc('add_barcode_product', { p_pharmacy_id: pharmacyId, p_code: code, p_name: name, p_form: form })
  if (error) failServer('addBarcodeProduct', error)
  return data as BarcodeMedicine
}

export type BarcodeLinkResult = { code: string; status: BarcodeStatus; medicine_id: string; pharmacies?: number }

/** The pharmacy pins a medicine on a code (« yes, this is it », or its own choice). Shared with every pharmacy. */
export async function setBarcodeLink(pharmacyId: string, code: string, medicineId: string): Promise<BarcodeLinkResult> {
  const { data, error } = await client().rpc('set_barcode_link', { p_pharmacy_id: pharmacyId, p_code: code, p_medicine_id: medicineId })
  if (error) failServer('setBarcodeLink', error)
  return data as BarcodeLinkResult
}

// ---------------------------------------------------------------------------- supervisor

export type AdminBarcodeRow = {
  code: string
  status: BarcodeStatus
  source: 'pharmacy' | 'registry' | 'bdpm' | 'admin'
  medicine_id: string
  medicine_name: string
  medicine_form: string | null
  pharmacies: number
  first_pharmacy: string | null
  linked_at: string
  candidates: number
  total_count: number
}

export type AdminBarcodeCounts = Record<BarcodeStatus, number>

export type AdminBarcodeDetail = {
  code: string
  status: BarcodeStatus
  source: AdminBarcodeRow['source']
  linked_at: string
  confirmed_at: string | null
  decided_at: string | null
  note: string | null
  linked_by: string | null
  decided_by: string | null
  medicine: BarcodeMedicine
  votes: { pharmacy_id: string; pharmacy: string; quartier: string | null; at: string; medicine: BarcodeMedicine }[]
  log: { at: string; action: string; pharmacy: string | null; medicine: string | null; actor: string | null; details: Record<string, unknown> }[]
}

export async function getAdminBarcodeCounts(): Promise<AdminBarcodeCounts> {
  const { data, error } = await client().rpc('admin_barcode_counts')
  if (error) failServer('getAdminBarcodeCounts', error)
  return data as AdminBarcodeCounts
}

export async function getAdminBarcodes(status: BarcodeStatus | null, query: string, offset = 0, limit = 50): Promise<AdminBarcodeRow[]> {
  const { data, error } = await client().rpc('admin_barcodes', { p_status: status, p_query: query || null, p_limit: limit, p_offset: offset })
  if (error) failServer('getAdminBarcodes', error)
  return (data as AdminBarcodeRow[] | null) ?? []
}

export async function getAdminBarcodeDetail(code: string): Promise<AdminBarcodeDetail> {
  const { data, error } = await client().rpc('admin_barcode_detail', { p_code: code })
  if (error) failServer('getAdminBarcodeDetail', error)
  return data as AdminBarcodeDetail
}

/** The supervisor decides: the code becomes official for this medicine (nobody overrides it afterwards). */
export async function adminSetBarcode(code: string, medicineId: string, note: string): Promise<void> {
  const { error } = await client().rpc('admin_set_barcode', { p_code: code, p_medicine_id: medicineId, p_note: note || null })
  if (error) failServer('adminSetBarcode', error)
}

export async function adminDeleteBarcode(code: string, note: string): Promise<void> {
  const { error } = await client().rpc('admin_delete_barcode', { p_code: code, p_note: note || null })
  if (error) failServer('adminDeleteBarcode', error)
}
