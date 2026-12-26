import { client, failServer } from './client'

/*
 * Pharmacy products (046, 047): visible to citizens at once; the supervisor reviews them afterwards. The items of a BGTE file that are not a registry medicine. Supervisor only.
 * Refusals (DataError 'rejected'): not_admin, group_not_found, invalid_decision, not_registry_medicine, invalid_state.
 */

export type UnregisteredState = 'pending' | 'preparation' | 'excluded' | 'unnamed'

export type UnregisteredGroup = {
  /** `c:<barcode>` or `n:<cleaned name>`. */
  key: string
  code: string | null
  label: string
  state: UnregisteredState
  /** Pharmacy product rows of the group / pharmacies that hold them. */
  products: number
  pharmacies: number
  names: string[]
  pharmacy_names: string[]
}

export type UnregisteredList = { total: number; groups: UnregisteredGroup[] }

export type UnregisteredCounts = {
  pending_products: number
  pending_groups: number
  preparation_products: number
  excluded_products: number
}

export type UnregisteredDecision = 'link' | 'preparation' | 'excluded' | 'include'

export async function getUnregisteredCounts(): Promise<UnregisteredCounts> {
  const { data, error } = await client().rpc('admin_unregistered_counts')
  if (error) failServer('getUnregisteredCounts', error)
  return data as UnregisteredCounts
}

/** Grouped by code, then by cleaned name; the most pharmacies first. */
export async function getUnregisteredGroups(
  search: string,
  state: UnregisteredState | 'all',
  offset = 0,
  limit = 30,
): Promise<UnregisteredList> {
  const { data, error } = await client().rpc('admin_unregistered_groups', {
    p_search: search.trim() || null,
    p_state: state,
    p_limit: limit,
    p_offset: offset,
  })
  if (error) failServer('getUnregisteredGroups', error)
  return data as UnregisteredList
}

/**
 * link: every pharmacy's product moves to the registry medicine (quantities, prices and batches stay each pharmacy's own) and the
 * code enters the dictionary as confirmed. preparation: stays a pharmacy product, visible to citizens. excluded: hidden from
 * citizens in every pharmacy, kept at the pharmacies for sales. include: undoes an exclusion (back to « to review », visible).
 */
export async function reviewUnregistered(
  groupKey: string,
  decision: UnregisteredDecision,
  targetId?: string,
): Promise<{ products: number; pharmacies: number; code_added: boolean }> {
  const { data, error } = await client().rpc('admin_review_unregistered', {
    p_group_key: groupKey,
    p_decision: decision,
    p_target_id: targetId ?? null,
  })
  if (error) failServer('reviewUnregistered', error)
  return data as { products: number; pharmacies: number; code_added: boolean }
}

/* Per pharmacy (047): the supervisor hides one item from citizens in ONE pharmacy; the pharmacy keeps it and keeps selling it. */

export type PharmacyItem = {
  medicine_id: string
  name: string
  form: string | null
  /** true = registry medicine, false = pharmacy product. */
  registry: boolean
  product_state: UnregisteredState | null
  /** Excluded in every pharmacy (hidden). */
  hidden_everywhere: boolean
  excluded_here: boolean
  /** What a citizen would see; never a quantity. */
  level: 'available' | 'low' | 'out'
}

export type PharmacyItemList = { total: number; items: PharmacyItem[] }

/** Excluded items first, then by name. Refusals (DataError 'rejected'): not_admin. */
export async function getPharmacyItems(
  pharmacyId: string,
  search: string,
  onlyExcluded: boolean,
  offset = 0,
  limit = 30,
): Promise<PharmacyItemList> {
  const { data, error } = await client().rpc('admin_pharmacy_items', {
    p_pharmacy_id: pharmacyId,
    p_search: search.trim() || null,
    p_only_excluded: onlyExcluded,
    p_limit: limit,
    p_offset: offset,
  })
  if (error) failServer('getPharmacyItems', error)
  return data as PharmacyItemList
}

/** Refusals (DataError 'rejected'): not_admin, item_not_found. */
export async function setPharmacyExclusion(pharmacyId: string, medicineId: string, excluded: boolean): Promise<void> {
  const { error } = await client().rpc('admin_set_pharmacy_exclusion', {
    p_pharmacy_id: pharmacyId,
    p_medicine_id: medicineId,
    p_excluded: excluded,
  })
  if (error) failServer('setPharmacyExclusion', error)
}
