import { client, failServer } from './client'
import type { DirectoryEntry } from './directory'
import type { SalePaymentMethod } from './sales'

/*
 * Suppliers, purchase invoices (056), supplier debts and returns (057). Server refusals become
 * DataError('rejected') with the server key as message; `details` carries the line number when there is one.
 * A worker never receives a debt nor the purchase price of an approved invoice: those fields are null.
 */

export type PaymentMethodCode = SalePaymentMethod['code']

export type PurchaseRights = {
  can_write: boolean
  /** Owner / co-owner: suppliers, payments, returns, settings. */
  can_manage: boolean
  can_approve: boolean
  sees_money: boolean
  worker_can_approve: boolean
}

export type PurchaseTerms = 'cash' | 'credit'
export type PurchaseStatus = 'draft' | 'approved' | 'cancelled'
export type DiscountKind = 'percent' | 'amount'

export type Supplier = {
  id: string
  name: string
  phone: string | null
  address: string | null
  note: string | null
  archived: boolean
  bank_account: string | null
  /** The pharmacy's number at the supplier. */
  customer_no: string | null
  rep_name: string | null
  other_phones: string[]
  /** Default payment terms of its invoices. */
  terms: PurchaseTerms
  credit_days: number | null
  /** Owed when the pharmacy started using the app; null for a worker. */
  opening_balance: number | null
  opening_date: string | null
  /** 063. */
  has_opening?: boolean
  gti_lines?: number
  /** 065: the pharmacy's own return delay, and the directory entry this supplier is. */
  return_hours?: number | null
  directory?: DirectoryEntry | null
  invoices: number
  purchases_total: number | null
  debt: number | null
  last_invoice: { id: string; ref: string; date: string; status: PurchaseStatus } | null
}

export type SupplierInput = {
  name: string
  phone: string
  address: string
  bankAccount: string
  note: string
  customerNo: string
  repName: string
  otherPhones: string[]
  terms: PurchaseTerms
  creditDays: number | null
}

export type PurchaseSummary = {
  id: string
  supplier_id: string
  supplier: string
  ref: string
  date: string
  terms: PurchaseTerms
  due_date: string | null
  status: PurchaseStatus
  lines: number
  boxes: number
  total: number | null
  outstanding: number | null
  created_by: string | null
  /** 064: dated on or before the opening balance — kept for the record, outside the debt. */
  in_opening?: boolean
}

export type PurchaseLine = {
  id: string
  medicine_id: string | null
  name: string
  form: string | null
  /** Only for a new product of a draft (087). */
  dci?: string | null
  is_new: boolean
  barcode: string | null
  /** Every box of the line, free ones included. */
  quantity: number
  /** 066. */
  free_quantity?: number
  supplier_code?: string | null
  /** The supplier's suggested public price (PVP) of one box. */
  public_price?: number | null
  /** quantity × price as written on the paper, before the line's discount. */
  gross_total: number | null
  discount_kind: DiscountKind | null
  discount_value: number | null
  /** What the line costs: after its own discount, before the invoice discount. */
  cost_total: number | null
  net_total: number | null
  /** Sale price of one box. */
  sale_price: number | null
  current_price: number | null
  expires_on: string | null
  batch_no: string | null
  returned: number
}

export type Purchase = {
  id: string
  supplier_id: string
  supplier: string
  ref: string
  date: string
  terms: PurchaseTerms
  due_date: string | null
  note: string | null
  /** The supplier's « Référence », optional. */
  reference: string | null
  /** Entry date. */
  created_at: string
  status: PurchaseStatus
  version: number
  sees_costs: boolean
  discount: number | null
  total: number | null
  outstanding: number | null
  created_by: string | null
  approved_by: string | null
  approved_at: string | null
  in_opening?: boolean
  /** 066: how long after the invoice date the supplier takes goods back. */
  return_hours?: number | null
  return_until?: string | null
  lines: PurchaseLine[]
  /** voided (067): the automatic payment of a cancelled cash invoice. */
  payments: { day: string; method: PaymentMethodCode | null; settle_reason?: SettleReason | null; amount: number; reference: string | null; by: string | null; voided?: boolean }[]
  /** 067: a cancelled invoice stays, with who cancelled it and why. */
  cancelled_at?: string | null
  cancelled_by?: string | null
  cancel_reason?: string | null
  returns: {
    day: string
    total: number
    debt_reduction: number
    refund_amount: number
    refund_method: PaymentMethodCode | null
    note: string | null
    boxes: number
  }[]
}

export type PurchaseDraftLine = {
  id: string
  medicine_id: string | null
  new_name: string | null
  new_form: string | null
  /** Active substance of a new product (087). */
  new_dci: string | null
  barcode: string | null
  quantity: number
  free_quantity: number
  supplier_code: string | null
  public_price: number | null
  /** Before the line's discount: the server takes it off. */
  cost_total: number | null
  discount_kind: DiscountKind | null
  discount_value: number | null
  sale_price: number | null
  expires_on: string | null
  batch_no: string | null
}

export type PurchaseDraft = {
  /** Chosen by the app: saving twice writes the same invoice. */
  id: string
  supplier_id: string
  ref: string
  date: string
  terms: PurchaseTerms
  due_date: string | null
  discount: number
  note: string
  reference: string
  /** 0 for a new invoice; then what the last save returned. */
  version: number
  lines: PurchaseDraftLine[]
}

export async function getPurchaseRights(pharmacyId: string): Promise<PurchaseRights> {
  const { data, error } = await client().rpc('get_purchase_settings', { p_pharmacy_id: pharmacyId })
  if (error) failServer('getPurchaseRights', error)
  return data as PurchaseRights
}

export async function setPurchaseSettings(pharmacyId: string, workerCanApprove: boolean): Promise<void> {
  const { error } = await client().rpc('set_purchase_settings', { p_pharmacy_id: pharmacyId, p_worker_can_approve: workerCanApprove })
  if (error) failServer('setPurchaseSettings', error)
}

export async function getSuppliers(pharmacyId: string): Promise<Supplier[]> {
  const { data, error } = await client().rpc('list_suppliers', { p_pharmacy_id: pharmacyId })
  if (error) failServer('getSuppliers', error)
  return (data as Supplier[] | null) ?? []
}

export async function saveSupplier(pharmacyId: string, supplierId: string | null, input: SupplierInput): Promise<string> {
  const { data, error } = await client().rpc('save_supplier', {
    p_pharmacy_id: pharmacyId,
    p_id: supplierId,
    p_name: input.name,
    p_phone: input.phone,
    p_address: input.address,
    p_bank_account: input.bankAccount,
    p_note: input.note,
    p_customer_no: input.customerNo,
    p_rep_name: input.repName,
    p_other_phones: input.otherPhones,
    p_terms: input.terms,
    p_credit_days: input.creditDays,
  })
  if (error) failServer('saveSupplier', error)
  return data as string
}

/** Owner / co-owner: what was already owed to the supplier on that day. 0 removes it. */
export async function setSupplierOpening(pharmacyId: string, supplierId: string, amount: number, date: string | null): Promise<void> {
  const { error } = await client().rpc('set_supplier_opening', {
    p_pharmacy_id: pharmacyId,
    p_supplier_id: supplierId,
    p_amount: amount,
    p_date: date,
  })
  if (error) failServer('setSupplierOpening', error)
}

export type StatementRow = {
  /** 'gti': an invoice read from GTI (063). */
  kind: 'invoice' | 'payment' | 'return' | 'gti'
  day: string
  /** null for a payment of the opening balance or one covering several invoices. */
  invoice_id: string | null
  ref: string | null
  debit: number
  credit: number
  method: PaymentMethodCode | null
  reference: string | null
  /** A return: its value, and the money received back (the rest lowered the debt). */
  returned: number | null
  refunded: number | null
  balance: number
  /** 066: a payment's key, for the photo of its receipt. */
  payment_key?: string | null
  /** 084: a payment without the till (no method). */
  settle_reason?: SettleReason | null
  settle_note?: string | null
  /** false: kept for the record, outside the debt (absent before 063). */
  counted?: boolean
}

export type SupplierStatement = {
  supplier: {
    id: string
    name: string
    customer_no: string | null
    rep_name: string | null
    phone: string | null
    other_phones: string[]
    address: string | null
  }
  opening_balance: number
  opening_date: string | null
  /** 063. */
  has_opening?: boolean
  gti_lines?: number
  total_debit: number
  total_credit: number
  balance: number
  rows: StatementRow[]
}

/** Owner, co-owner, viewer. */
export async function getSupplierStatement(pharmacyId: string, supplierId: string): Promise<SupplierStatement> {
  const { data, error } = await client().rpc('supplier_statement', { p_pharmacy_id: pharmacyId, p_supplier_id: supplierId })
  if (error) failServer('getSupplierStatement', error)
  return data as SupplierStatement
}

export async function archiveSupplier(pharmacyId: string, supplierId: string, archived: boolean): Promise<void> {
  const { error } = await client().rpc('archive_supplier', { p_pharmacy_id: pharmacyId, p_id: supplierId, p_archived: archived })
  if (error) failServer('archiveSupplier', error)
}

export async function deleteSupplier(pharmacyId: string, supplierId: string): Promise<void> {
  const { error } = await client().rpc('delete_supplier', { p_pharmacy_id: pharmacyId, p_id: supplierId })
  if (error) failServer('deleteSupplier', error)
}

export async function getPurchases(
  pharmacyId: string,
  filter: { supplierId?: string | null; status?: PurchaseStatus | null; limit?: number; offset?: number } = {},
): Promise<{ total_count: number; invoices: PurchaseSummary[] }> {
  const { data, error } = await client().rpc('list_purchases', {
    p_pharmacy_id: pharmacyId,
    p_supplier_id: filter.supplierId ?? null,
    p_status: filter.status ?? null,
    p_limit: filter.limit ?? 50,
    p_offset: filter.offset ?? 0,
  })
  if (error) failServer('getPurchases', error)
  return data as { total_count: number; invoices: PurchaseSummary[] }
}

export async function getPurchase(pharmacyId: string, invoiceId: string): Promise<Purchase> {
  const { data, error } = await client().rpc('get_purchase', { p_pharmacy_id: pharmacyId, p_invoice_id: invoiceId })
  if (error) failServer('getPurchase', error)
  return data as Purchase
}

/** An internal number for an invoice the supplier did not number: INT-2026-0001 (060). */
export async function getInternalInvoiceRef(pharmacyId: string): Promise<string> {
  const { data, error } = await client().rpc('next_invoice_ref', { p_pharmacy_id: pharmacyId })
  if (error) failServer('getInternalInvoiceRef', error)
  return data as string
}

/** Returns the new version. Errors include draft_conflict (saved elsewhere since it was read) and duplicate_invoice. */
export async function savePurchaseDraft(pharmacyId: string, draft: PurchaseDraft): Promise<number> {
  const { data, error } = await client().rpc('save_purchase_draft', { p_pharmacy_id: pharmacyId, p_invoice: draft })
  if (error) failServer('savePurchaseDraft', error)
  return data as number
}

export async function deletePurchaseDraft(pharmacyId: string, invoiceId: string): Promise<void> {
  const { error } = await client().rpc('delete_purchase_draft', { p_pharmacy_id: pharmacyId, p_invoice_id: invoiceId })
  if (error) failServer('deletePurchaseDraft', error)
}

/** Once only: the boxes enter the stock. `method` pays a cash invoice. */
export async function approvePurchase(
  pharmacyId: string,
  invoiceId: string,
  version: number,
  method: PaymentMethodCode,
): Promise<{ lines: number; boxes: number; new_products: number }> {
  const { data, error } = await client().rpc('approve_purchase', {
    p_pharmacy_id: pharmacyId,
    p_invoice_id: invoiceId,
    p_version: version,
    p_method: method,
  })
  if (error) failServer('approvePurchase', error)
  return data as { lines: number; boxes: number; new_products: number }
}

export type PurchaseMatch = { medicine_id: string; name: string; form: string | null; sale_price: number | null }

/**
 * For an imported file: by barcode, by the supplier's own code, then by name (also the one in parentheses). null where
 * the line is not known.
 */
export async function matchPurchaseRows(
  pharmacyId: string,
  rows: { name: string; codes: string[]; supplier_code?: string }[],
  supplierId: string | null = null,
): Promise<(PurchaseMatch | null)[]> {
  const { data, error } = await client().rpc('match_purchase_rows', { p_pharmacy_id: pharmacyId, p_rows: rows, p_supplier_id: supplierId })
  if (error) failServer('matchPurchaseRows', error)
  return (data as (PurchaseMatch | null)[]).map((m) => (m?.medicine_id ? m : null))
}

// ---------------------------------------------------------------------------- debts and returns (057)

export async function paySupplier(
  pharmacyId: string,
  input: {
    key: string
    supplierId: string
    amount: number
    method: PaymentMethodCode
    invoiceId?: string | null
    /** The invoices the pharmacist chose; none = the opening balance, then the oldest due first. */
    invoiceIds?: string[] | null
    reference?: string
  },
): Promise<void> {
  const { error } = await client().rpc('pay_supplier', {
    p_pharmacy_id: pharmacyId,
    p_key: input.key,
    p_supplier_id: input.supplierId,
    p_amount: input.amount,
    p_method: input.method,
    p_invoice_id: input.invoiceId ?? null,
    p_reference: input.reference ?? null,
    p_invoice_ids: input.invoiceIds ?? null,
  })
  if (error) failServer('paySupplier', error)
}

export const SETTLE_REASONS = ['credit_note', 'owner_money', 'correction'] as const
export type SettleReason = (typeof SETTLE_REASONS)[number]

/**
 * 084. Owner / co-owner: lowers what is owed like a payment, but no money leaves: the till never sees it.
 * Shared over the invoices as paySupplier. Errors: those of paySupplier, and reason_required.
 */
export async function settleSupplier(
  pharmacyId: string,
  input: {
    key: string
    supplierId: string
    amount: number
    reason: SettleReason
    note?: string
    invoiceId?: string | null
    invoiceIds?: string[] | null
  },
): Promise<void> {
  const { error } = await client().rpc('settle_supplier', {
    p_pharmacy_id: pharmacyId,
    p_key: input.key,
    p_supplier_id: input.supplierId,
    p_amount: input.amount,
    p_reason: input.reason,
    p_note: input.note || null,
    p_invoice_id: input.invoiceId ?? null,
    p_invoice_ids: input.invoiceIds ?? null,
  })
  if (error) failServer('settleSupplier', error)
}

export async function returnPurchase(
  pharmacyId: string,
  input: { key: string; invoiceId: string; lines: { line_id: string; quantity: number }[]; refundMethod: PaymentMethodCode; note: string },
): Promise<{ total: number; debt_reduction: number; refund_amount: number }> {
  const { data, error } = await client().rpc('return_purchase', {
    p_pharmacy_id: pharmacyId,
    p_key: input.key,
    p_invoice_id: input.invoiceId,
    p_lines: input.lines,
    p_refund_method: input.refundMethod,
    p_note: input.note,
  })
  if (error) failServer('returnPurchase', error)
  return data as { total: number; debt_reduction: number; refund_amount: number }
}

/**
 * 067. Owner / co-owner: an invoice entered by mistake. The boxes leave the batches it created, the debt goes, and the
 * previous prices come back. Errors: reason_required, has_returns, boxes_sold (details = JSON BoxesSold[]),
 * already_cancelled, not_approved, invoice_not_found, not_owner, viewer_read_only.
 */
export async function cancelPurchase(pharmacyId: string, invoiceId: string, reason: string): Promise<{ boxes: number; cash_back: number }> {
  const { data, error } = await client().rpc('cancel_purchase', { p_pharmacy_id: pharmacyId, p_invoice_id: invoiceId, p_reason: reason })
  if (error) failServer('cancelPurchase', error)
  return data as { boxes: number; cash_back: number }
}

export type BoxesSold = { name: string; boxes: number; missing: number }

export type PurchaseAlerts = {
  count: number
  total: number
  overdue: number
  items: { id: string; supplier: string; ref: string; due_date: string; outstanding: number }[]
}

export async function getPurchaseAlerts(pharmacyId: string): Promise<PurchaseAlerts> {
  const { data, error } = await client().rpc('purchase_alerts', { p_pharmacy_id: pharmacyId })
  if (error) failServer('getPurchaseAlerts', error)
  return data as PurchaseAlerts
}

export type PurchaseStats = {
  purchases: number
  invoices: number
  returns: number
  paid: number
  debt: number
  stock_value: number
  unpriced_boxes: number
  top_suppliers: { name: string; total: number; invoices: number }[]
}

export async function getPurchaseStats(pharmacyId: string, from: string, to: string): Promise<PurchaseStats> {
  const { data, error } = await client().rpc('purchase_stats', { p_pharmacy_id: pharmacyId, p_from: from, p_to: to })
  if (error) failServer('getPurchaseStats', error)
  return data as PurchaseStats
}
