import { client, failServer } from './client'
import type { SettleReason } from './purchases'
import type { PaymentMethodCode } from './purchases'

/*
 * Customers who buy on credit (062), the upload of GTI's payments file, the journal of money movements and the last
 * price of a supplier (063). Server refusals become DataError('rejected') with the server key as message.
 */

async function rpc<T>(scope: string, name: string, args: Record<string, unknown>): Promise<T> {
  const { data, error } = await client().rpc(name, args)
  if (error) failServer(scope, error)
  return data as T
}

// ---------------------------------------------------------------------------- customers

export type CustomerKind = 'person' | 'doctor' | 'company' | 'insurance'
export const CUSTOMER_KINDS: CustomerKind[] = ['person', 'doctor', 'company', 'insurance']

export type Customer = {
  id: string
  name: string
  phone: string | null
  kind: CustomerKind
  /** null = no limit. It warns, it never blocks. */
  credit_limit: number | null
  opening_balance: number
  opening_date: string | null
  has_opening: boolean
  note: string | null
  archived: boolean
  balance: number
  /** Credit sales and payments recorded in Dawaï. */
  moves: number
  /** Invoices of this name read from GTI (absent before 063). */
  gti_lines?: number
}

/** Owner, co-owner, viewer, and a worker allowed to sell on credit (else credit_not_allowed). */
export async function getCustomers(pharmacyId: string): Promise<Customer[]> {
  return (await rpc<Customer[] | null>('getCustomers', 'list_customers', { p_pharmacy_id: pharmacyId })) ?? []
}

export type CustomerInput = { name: string; phone: string; kind: CustomerKind; creditLimit: number | null; note: string }

export const saveCustomer = (pharmacyId: string, customerId: string | null, input: CustomerInput) =>
  rpc<string>('saveCustomer', 'save_customer', {
    p_pharmacy_id: pharmacyId,
    p_id: customerId,
    p_name: input.name,
    p_phone: input.phone,
    p_kind: input.kind,
    p_credit_limit: input.creditLimit,
    p_note: input.note,
  })

/** 0 with a date: nothing owed that day. 0 without a date: no opening balance. */
export const setCustomerOpening = (pharmacyId: string, customerId: string, amount: number, date: string | null) =>
  rpc<void>('setCustomerOpening', 'set_customer_opening', { p_pharmacy_id: pharmacyId, p_customer_id: customerId, p_amount: amount, p_date: date })

export const archiveCustomer = (pharmacyId: string, customerId: string, archived: boolean) =>
  rpc<void>('archiveCustomer', 'archive_customer', { p_pharmacy_id: pharmacyId, p_id: customerId, p_archived: archived })

export const deleteCustomer = (pharmacyId: string, customerId: string) =>
  rpc<void>('deleteCustomer', 'delete_customer', { p_pharmacy_id: pharmacyId, p_id: customerId })

export const payCustomer = (
  pharmacyId: string,
  payment: { key: string; customerId: string; amount: number; method: PaymentMethodCode; reference: string },
) =>
  rpc<{ replayed: boolean }>('payCustomer', 'pay_customer', {
    p_pharmacy_id: pharmacyId,
    p_key: payment.key,
    p_customer_id: payment.customerId,
    p_amount: payment.amount,
    p_method: payment.method,
    p_reference: payment.reference,
  })

export const setCreditSettings = (pharmacyId: string, workerCanCredit: boolean) =>
  rpc<void>('setCreditSettings', 'set_credit_settings', { p_pharmacy_id: pharmacyId, p_worker_can_credit: workerCanCredit })

export type CustomerStatementRow = {
  kind: 'sale' | 'payment' | 'return' | 'gti'
  day: string
  debit: number
  credit: number
  method: PaymentMethodCode | null
  reference: string | null
  /** The code of a GTI invoice. */
  ref?: string | null
  /** A sale: its medicines. */
  details: string | null
  by: string | null
  balance: number
  /** false: kept for the record, outside the debt. */
  counted: boolean
}

export type CustomerStatement = {
  customer: { id: string; name: string; phone: string | null; kind: CustomerKind; credit_limit: number | null; note: string | null }
  opening_balance: number
  opening_date: string | null
  has_opening: boolean
  gti_lines?: number
  total_debit: number
  total_credit: number
  balance: number
  rows: CustomerStatementRow[]
}

export const getCustomerStatement = (pharmacyId: string, customerId: string) =>
  rpc<CustomerStatement>('getCustomerStatement', 'customer_statement', { p_pharmacy_id: pharmacyId, p_customer_id: customerId })

// ---------------------------------------------------------------------------- GTI « Suivi des Paies »

export type GtiKind = 'supplier' | 'customer' | 'ignore'
export type GtiRow = { party: string; code: string; amount: string; due: string; user: string }
export type GtiParty = {
  key: string
  name: string
  lines: number
  amount: number
  new: number
  updated: number
  unchanged: number
  /** The class saved by an earlier upload. */
  kind: GtiKind | null
  suggestion: 'supplier' | 'customer' | null
  /** 065: the directory's distributor of this name. */
  directory?: string | null
}
export type GtiPreview = { lines: number; left_out: number; parties: GtiParty[] }
export type GtiCounts = {
  new: number
  updated: number
  unchanged: number
  ignored: number
  left_out: number
  suppliers_created: number
  customers_created: number
  linked: number
}
export type GtiLast = { sync_id: string; at: string; file_name: string | null; counts: GtiCounts; until: string; can_undo: boolean }

export const previewGti = (pharmacyId: string, rows: GtiRow[]) =>
  rpc<GtiPreview>('previewGti', 'gti_preview', { p_pharmacy_id: pharmacyId, p_rows: rows })

export const applyGti = (
  pharmacyId: string,
  syncId: string,
  fileName: string,
  rows: GtiRow[],
  classes: { key: string; kind: GtiKind }[],
) =>
  rpc<GtiCounts>('applyGti', 'gti_apply', {
    p_pharmacy_id: pharmacyId,
    p_sync_id: syncId,
    p_file_name: fileName,
    p_rows: rows,
    p_classes: classes,
  })

export const getLastGti = (pharmacyId: string) => rpc<GtiLast | null>('getLastGti', 'gti_last', { p_pharmacy_id: pharmacyId })

export const undoGti = (pharmacyId: string, syncId: string) =>
  rpc<{ removed: number; restored: number; kept: number }>('undoGti', 'gti_undo', { p_pharmacy_id: pharmacyId, p_sync_id: syncId })

// ---------------------------------------------------------------------------- journal and summary

export type MoveKind = 'invoice' | 'payment' | 'return' | 'sale' | 'collection'
export const MOVE_KINDS: MoveKind[] = ['invoice', 'payment', 'return', 'sale', 'collection']
export type PartySide = 'supplier' | 'customer'

export type PartyMove = {
  key: string
  side: PartySide
  party_id: string
  party: string
  kind: MoveKind
  source: 'dawai' | 'gti'
  day: string
  at: string
  amount: number
  method: PaymentMethodCode | null
  /** 084: a supplier payment without the till. */
  settle_reason?: SettleReason | null
  by: string | null
  ref: string | null
  reference: string | null
  note: string | null
  details: string | null
  invoice_id: string | null
  due_date: string | null
  counted: boolean
}

export type MoveFilter = {
  from: string | null
  to: string | null
  kind: MoveKind | null
  side: PartySide | null
  partyId: string | null
}

export const getPartyMoves = (pharmacyId: string, filter: MoveFilter, limit = 50, offset = 0) =>
  rpc<{ total_count: number; rows: PartyMove[] }>('getPartyMoves', 'party_transactions', {
    p_pharmacy_id: pharmacyId,
    p_from: filter.from,
    p_to: filter.to,
    p_kinds: filter.kind ? [filter.kind] : null,
    p_side: filter.side,
    p_party: filter.partyId,
    p_limit: limit,
    p_offset: offset,
  })

export type PartySummary = { owed_suppliers: number; owed_by_customers: number; due_soon: number; missing_opening: number }

export const getPartySummary = (pharmacyId: string) => rpc<PartySummary>('getPartySummary', 'party_summary', { p_pharmacy_id: pharmacyId })

// ---------------------------------------------------------------------------- last price of a medicine

export type PriceMemory = {
  last: { supplier_id: string; supplier: string; unit_cost: number; day: string }
  /** The same supplier as asked, when it sold this medicine. */
  same: { unit_cost: number; day: string } | null
}

export const getPriceMemory = (pharmacyId: string, medicineIds: string[], supplierId: string | null) =>
  rpc<Record<string, PriceMemory>>('getPriceMemory', 'supplier_price_memory', {
    p_pharmacy_id: pharmacyId,
    p_medicine_ids: medicineIds,
    p_supplier_id: supplierId,
  })
