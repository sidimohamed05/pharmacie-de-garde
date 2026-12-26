import { client, failServer } from './client'
import type { PurchaseTerms } from './purchases'

/*
 * The shared supplier directory (065): distributors entered once by the supervisor, added by each pharmacy with one
 * tap. A pharmacy keeps only its own data (customer number, terms, representative, opening balance).
 */

export type SupplierKind = 'medicines' | 'care' | 'baby'
export const SUPPLIER_KINDS: SupplierKind[] = ['medicines', 'care', 'baby']

export type DirectoryFields = {
  name: string
  /** Other writings of the same name (SOMOPHAR / SOMAPHAR). */
  aliases: string[]
  kind: SupplierKind
  activity: string | null
  address: string | null
  phones: string[]
  whatsapp: string | null
  email: string | null
  website: string | null
  nif: string | null
  rc: string | null
  payment_accounts: string[]
  return_hours_nktt: number | null
  return_hours_interior: number | null
}

export type DirectoryEntry = DirectoryFields & { id: string }
/** `supplier_id`: the pharmacy already has this distributor. */
export type PharmacyDirectoryEntry = DirectoryEntry & { supplier_id: string | null }

export type AdminDirectoryEntry = DirectoryEntry & {
  /** Something of the entry still to check, shown to the supervisor only. */
  check_note: string | null
  archived: boolean
  pharmacies: number
}

export type AdminDirectory = {
  /** How many credit customers all pharmacies have: a count, never who they are. */
  customers: number
  entries: AdminDirectoryEntry[]
  /** Suppliers pharmacies added themselves that match no entry. */
  unlinked: { name: string; pharmacies: number; phone: string | null; address: string | null }[]
}

async function rpc<T>(scope: string, name: string, args?: Record<string, unknown>): Promise<T> {
  const { data, error } = await client().rpc(name, args)
  if (error) failServer(scope, error)
  return data as T
}

export const getSupplierDirectory = async (pharmacyId: string) =>
  (await rpc<PharmacyDirectoryEntry[] | null>('getSupplierDirectory', 'list_supplier_directory', { p_pharmacy_id: pharmacyId })) ?? []

/** null: back to the directory's delay. */
export const setSupplierReturnHours = (pharmacyId: string, supplierId: string, hours: number | null) =>
  rpc<void>('setSupplierReturnHours', 'set_supplier_return_hours', { p_pharmacy_id: pharmacyId, p_supplier_id: supplierId, p_hours: hours })

export type SupplierAccountRow = { name: string; customer_no: string; terms: PurchaseTerms | ''; credit_days: number | null }
export type SupplierAccountResult = { name: string; match: 'mine' | 'directory' | 'new' | 'invalid'; supplier: string | null }

/** « My numbers at the suppliers ». `apply` false only says what each row would do. */
export const importSupplierAccounts = (pharmacyId: string, rows: SupplierAccountRow[], apply: boolean) =>
  rpc<SupplierAccountResult[]>('importSupplierAccounts', 'import_supplier_accounts', { p_pharmacy_id: pharmacyId, p_rows: rows, p_apply: apply })

export const getAdminDirectory = () => rpc<AdminDirectory>('getAdminDirectory', 'admin_supplier_directory')

export const saveDirectoryEntry = (id: string | null, data: DirectoryFields & { check_note: string | null }) =>
  rpc<string>('saveDirectoryEntry', 'admin_save_supplier_directory', { p_id: id, p_data: data })

export const archiveDirectoryEntry = (id: string, archived: boolean) =>
  rpc<void>('archiveDirectoryEntry', 'admin_archive_supplier_directory', { p_id: id, p_archived: archived })

/** `entryId`: the name is another writing of that entry. null: stop proposing it. */
export const resolveSupplierName = (name: string, entryId: string | null) =>
  rpc<void>('resolveSupplierName', 'admin_resolve_supplier_name', { p_name: name, p_id: entryId })
