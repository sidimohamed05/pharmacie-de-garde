import { client, failServer } from './client'

/*
 * Pharmacy products (046): the items of a BGTE file that are not a registry medicine. Supervisor only.
 * Refusals (DataError 'rejected'): not_admin, group_not_found, invalid_decision, not_registry_medicine, invalid_state.
 */

export type UnregisteredState = 'pending' | 'preparation' | 'unregistered'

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
  unregistered_products: number
}

export type UnregisteredDecision = 'link' | 'preparation' | 'unregistered'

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
 * code enters the dictionary as confirmed. preparation: stays a pharmacy product, visible to citizens. unregistered: stays hidden.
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
