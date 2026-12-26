import { client, failServer } from './client'

/*
 * BGTE stock synchronisation (046) and the margin rule.
 * Refusals (DataError 'rejected', server key as message): not_owner, subscription_inactive, invalid_quantity,
 * medicine_not_found, import_too_many_rows, sync_not_found, sync_closed, too_many_missing, invalid_rate, not_admin,
 * too_many_private_products (a pharmacy cannot hold more than 100000 pharmacy products).
 * « row N » is in DataError.details for a bad row of a chunk.
 */

export type PricingRounding = 'nearest' | 'up5' | 'up10' | 'none'

export type PricingRulesData = {
  threshold: number
  low_rate: number
  high_rate: number
  rounding_mode: PricingRounding
  default_threshold: number
  default_low_rate: number
  default_high_rate: number
  default_rounding_mode: PricingRounding
  /** The pharmacy has values of its own. */
  custom: boolean
}

/** A pharmacy's own values; null = the general one. */
export type PharmacyPricing = {
  lowRate: number | null
  highRate: number | null
  threshold: number | null
  rounding: PricingRounding | null
}

/** The rules of a pharmacy (members), or the global ones (null). */
export async function getPricingRules(pharmacyId: string | null): Promise<PricingRulesData> {
  const { data, error } = await client().rpc('get_pricing_rules', {
    p_pharmacy_id: pharmacyId,
  })
  if (error) failServer('getPricingRules', error)
  return data as PricingRulesData
}

/** Owner / co-owner: the pharmacy's own values; all null = back to the general rule. */
export async function setPharmacyPricing(pharmacyId: string, own: PharmacyPricing): Promise<PricingRulesData> {
  const { data, error } = await client().rpc('set_pharmacy_pricing', {
    p_pharmacy_id: pharmacyId,
    p_low_rate: own.lowRate,
    p_high_rate: own.highRate,
    p_threshold: own.threshold,
    p_rounding_mode: own.rounding,
  })
  if (error) failServer('setPharmacyPricing', error)
  return data as PricingRulesData
}

/** Supervisor: the global rule. */
export async function adminSetPricing(rules: {
  threshold: number
  lowRate: number
  highRate: number
  rounding: PricingRounding
}): Promise<PricingRulesData> {
  const { data, error } = await client().rpc('admin_set_pricing', {
    p_threshold: rules.threshold,
    p_low_rate: rules.lowRate,
    p_high_rate: rules.highRate,
    p_rounding_mode: rules.rounding,
  })
  if (error) failServer('adminSetPricing', error)
  return data as PricingRulesData
}

export type BgteCandidate = {
  id: string
  name: string
  dci: string | null
  form: string | null
  score: number
  strong: boolean
}
export type BgteMatchStatus = 'linked' | 'ignored' | 'barcode' | 'cip' | 'name' | 'suggested' | 'none'
export type BgteMatch = {
  i: number
  status: BgteMatchStatus
  medicine_id: string | null
  candidates: BgteCandidate[]
}
/** `i` = the row's own number (unique in the call). `link_only` = only look at the saved links (cheap; for items nobody will ask about). */
export type BgteMatchRow = {
  i: number
  key: string
  barcode: string | null
  cip13: string[]
  name: string
  link_only?: boolean
  /** Keys an earlier import used for this item (swapped lines, 051). */
  old_keys?: string[]
  /** No name in the file: an item already imported is looked up by its barcode again (051). */
  needs_name?: boolean
}

const MATCH_SIZE = 250

/** Owner / supervisor: for each item, the pharmacy's saved link, else the barcode dictionary, the CIP7, the name. Writes nothing. */
export async function bgteMatch(pharmacyId: string, rows: BgteMatchRow[], onProgress?: (done: number) => void): Promise<BgteMatch[]> {
  const out: BgteMatch[] = []
  for (let i = 0; i < rows.length; i += MATCH_SIZE) {
    const { data, error } = await client().rpc('bgte_match', {
      p_pharmacy_id: pharmacyId,
      p_rows: rows.slice(i, i + MATCH_SIZE),
    })
    if (error) failServer('bgteMatch', error)
    out.push(...(data as BgteMatch[]))
    onProgress?.(out.length)
  }
  return out
}

export type BgteSyncStart = {
  sync_id: string
  first_sync: boolean
  on_behalf: boolean
}

/** Opens an upload: `preview` writes nothing but is closed by bgteFinishSync like an apply. */
export async function bgteStartSync(pharmacyId: string, fileName: string, onlyInStock: boolean, preview: boolean): Promise<BgteSyncStart> {
  const { data, error } = await client().rpc('bgte_start_sync', {
    p_pharmacy_id: pharmacyId,
    p_file_name: fileName,
    p_only_in_stock: onlyInStock,
    p_preview: preview,
  })
  if (error) failServer('bgteStartSync', error)
  return data as BgteSyncStart
}

/**
 * One item. With `medicine_id` it is tied to that medicine; WITHOUT it, it becomes a pharmacy product (named `name`, with its real
 * barcode if any): nobody is ever asked about an item. `ignore` = a link saved long ago as « ignored ».
 */
export type BgteSyncRow = {
  key: string
  medicine_id?: string
  ignore?: boolean
  name?: string
  stock?: number
  pump?: number | null
  price?: number | null
  label?: string
  /** Every code of the item: each one finds it at the till. */
  barcodes?: string[]
  old_keys?: string[]
  /** Boxes by expiry date, when the file gives dates. */
  batches?: { expires_on: string; quantity: number }[]
}

export type BgteChange = {
  key: string
  medicine_id: string
  kind: 'new' | 'changed'
  prev_quantity: number | null
  new_quantity: number
  prev_price: number | null
  new_price: number | null
}

export type BgteChunkResult = {
  created: number
  changed: number
  unchanged: number
  skipped: number
  ignored: number
  duplicate: number
  off_rule: number
  above_rule: number
  rule_priced: number
  /** Rows tied to a registry medicine / rows that are pharmacy products. */
  linked: number
  private: number
  changes: BgteChange[]
}

export const BGTE_CHUNK = 500

/** `chunk` numbers the call inside the upload: sent twice (lost answer, resume), it is applied once. */
export async function bgteSyncChunk(syncId: string, rows: BgteSyncRow[], chunk: number): Promise<BgteChunkResult> {
  const { data, error } = await client().rpc('bgte_sync_chunk', {
    p_sync_id: syncId,
    p_rows: rows,
    p_chunk: chunk,
  })
  if (error) failServer('bgteSyncChunk', error)
  return data as BgteChunkResult
}

export type BgteFinishResult = {
  missing?: number
  linked_in_stock?: number
  too_many?: boolean
  zeroed?: number
  linked?: number
  private?: number
}

/**
 * Closes the upload. `zeroMissing` = the file is the whole stock: what disappeared from it goes to 0;
 * `confirmMany` = « yes, most of the pharmacy is meant to go to 0 ».
 */
export async function bgteFinishSync(syncId: string, confirmMany = false, zeroMissing = true): Promise<BgteFinishResult> {
  const { data, error } = await client().rpc('bgte_finish_sync', {
    p_sync_id: syncId,
    p_confirm_many: confirmMany,
    p_zero_missing: zeroMissing,
  })
  if (error) failServer('bgteFinishSync', error)
  return data as BgteFinishResult
}

export type BgteLogEntry = {
  id: string
  at: string
  by: string | null
  on_behalf: boolean
  file_name: string | null
  first_sync: boolean
  created: number
  changed: number
  unchanged: number
  zeroed: number
  skipped: number
  ignored: number
  off_rule: number
  linked: number
  private: number
}

export async function getBgteLog(pharmacyId: string, limit = 10): Promise<BgteLogEntry[]> {
  const { data, error } = await client().rpc('bgte_sync_log', {
    p_pharmacy_id: pharmacyId,
    p_limit: limit,
  })
  if (error) failServer('getBgteLog', error)
  return data as BgteLogEntry[]
}

export type BgteSummary = {
  links: number
  ignored: number
  syncs: number
  last_at: string | null
  subscription_active: boolean
}

export async function getBgteSummary(pharmacyId: string): Promise<BgteSummary> {
  const { data, error } = await client().rpc('bgte_summary', {
    p_pharmacy_id: pharmacyId,
  })
  if (error) failServer('getBgteSummary', error)
  return data as BgteSummary
}

/** The columns the user mapped by hand for this pharmacy (role → column index), or null. */
export async function getBgteLayout(pharmacyId: string): Promise<Record<string, number> | null> {
  const { data, error } = await client().rpc('bgte_get_layout', {
    p_pharmacy_id: pharmacyId,
  })
  if (error) failServer('getBgteLayout', error)
  return (data as Record<string, number> | null) ?? null
}

export async function saveBgteLayout(pharmacyId: string, columns: Record<string, number>): Promise<void> {
  const { error } = await client().rpc('bgte_save_layout', {
    p_pharmacy_id: pharmacyId,
    p_columns: columns,
  })
  if (error) failServer('saveBgteLayout', error)
}

export type RecomputeResult = {
  applied: boolean
  changed: number
  unchanged: number
  /** Items without a known purchase price: never touched. */
  no_cost: number
  sample: { medicine_id: string; name: string; old: number | null; new: number }[]
}

/** Owner / co-owner: the margin rule applied to the current prices. Preview first (`preview = true`: nothing changes). */
export async function recomputePrices(pharmacyId: string, preview: boolean): Promise<RecomputeResult> {
  const { data, error } = await client().rpc('recompute_prices', {
    p_pharmacy_id: pharmacyId,
    p_preview: preview,
  })
  if (error) failServer('recomputePrices', error)
  return data as RecomputeResult
}

// ---------------------------------------------------------------------------- undo of the last upload (050)

export type LastImport = {
  sync_id: string
  file_name: string | null
  started_at: string
  created: number
  changed: number
  zeroed: number
  undone_at: string | null
  /** 24 hours after the upload. */
  until: string
  can_undo: boolean
}

/** Owner / co-owner: the pharmacy's last upload, or null. */
export async function getLastImport(pharmacyId: string): Promise<LastImport | null> {
  const { data, error } = await client().rpc('last_import', { p_pharmacy_id: pharmacyId })
  if (error) failServer('getLastImport', error)
  return (data as LastImport | null) ?? null
}

/** kept: items it created that were sold or reserved since. Errors: not_owner, not_last_import, already_undone, undo_expired. */
export async function undoLastImport(pharmacyId: string, syncId: string): Promise<{ removed: number; restored: number; kept: number }> {
  const { data, error } = await client().rpc('undo_last_import', { p_pharmacy_id: pharmacyId, p_sync_id: syncId })
  if (error) failServer('undoLastImport', error)
  return data as { removed: number; restored: number; kept: number }
}
