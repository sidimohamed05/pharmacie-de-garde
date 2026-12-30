import type { SalePosition } from '../lib/saleLocation'
import { client, failServer } from './client'
import { readAllPages } from './pages'

/*
 * Sales of several medicines at once, payment methods, price rights, log, totals and cash closing (050).
 * Server refusals become DataError('rejected') with the server key as message; `details` carries the medicine id
 * for a refusal about one line of the cart.
 */

export type SalePaymentMethod = {
  code: string
  name_ar: string
  name_fr: string
  name_en: string
  /** The pharmacy accepts it (cash always). */
  enabled: boolean
  merchant_code: string | null
}

export type SaleSettings = {
  /** What the signed-in member may do (owner / co-owner: everything). */
  can_edit_price: boolean
  max_discount: number
  /** The rule set for workers. */
  worker_can_edit_price: boolean
  worker_max_discount: number
  /** 062: workers may sell on credit and record customers' payments. */
  worker_can_credit?: boolean
  /** 067 (absent before it): workers may return their own sales, within so many hours. */
  worker_can_return?: boolean
  worker_return_hours?: number
  methods: SalePaymentMethod[]
}

export async function getSaleSettings(pharmacyId: string): Promise<SaleSettings> {
  const { data, error } = await client().rpc('get_sale_settings', { p_pharmacy_id: pharmacyId })
  if (error) failServer('getSaleSettings', error)
  return data as SaleSettings
}

/** Owner / co-owner. Errors: not_owner, invalid_discount, invalid_payment, subscription_inactive. */
export async function setSaleSettings(
  pharmacyId: string,
  input: { workerCanEdit: boolean; workerMax: number; methods: { code: string; enabled: boolean; merchant_code: string }[] },
): Promise<void> {
  const { error } = await client().rpc('set_sale_settings', {
    p_pharmacy_id: pharmacyId,
    p_worker_can_edit: input.workerCanEdit,
    p_worker_max: input.workerMax,
    p_methods: input.methods,
  })
  if (error) failServer('setSaleSettings', error)
}

/** A medicine of the stock as the selling screen needs it. quantity: boxes that can be sold (expired ones out). */
export type SellItem = {
  medicine_id: string
  name: string
  dci: string | null
  form: string | null
  sale_price: number | null
  quantity: number
  expired: number
  barcodes: string[]
}

export function getSellCatalog(pharmacyId: string): Promise<SellItem[]> {
  return readAllPages<SellItem>(
    (from, to, withCount) =>
      client()
        .rpc('sell_catalog', { p_pharmacy_id: pharmacyId }, withCount ? { count: 'exact' } : {})
        .order('name')
        .order('medicine_id')
        .range(from, to),
    (error) => failServer('getSellCatalog', error),
  )
}

/**
 * Any writing member (076): purchase price of one box, by medicine id; a medicine without a known price is absent.
 * Display only: the sale and its profit are computed by the server from its own records.
 */
export async function getSaleCosts(pharmacyId: string): Promise<Record<string, number>> {
  const rows = await readAllPages<{ medicine_id: string; unit_cost: number }>(
    (from, to, withCount) =>
      client()
        .rpc('sale_costs', { p_pharmacy_id: pharmacyId }, withCount ? { count: 'exact' } : {})
        .order('medicine_id')
        .range(from, to),
    (error) => failServer('getSaleCosts', error),
  )
  return Object.fromEntries(rows.map((r) => [r.medicine_id, r.unit_cost]))
}

/** customer_id: with the method « credit » only (062). */
export type CartPayment = { method: string; amount: number; reference?: string; customer_id?: string }
export type CartSale = {
  /** Chosen by the phone: the same key sent twice records one sale. */
  key: string
  pharmacyId: string
  /** unit_price only when it differs from the registered price, or when there is none. */
  items: { medicine_id: string; quantity: number; unit_price?: number }[]
  /** MRU off the whole ticket. */
  discount: number
  payments: CartPayment[]
  cashReceived: number | null
  /** 059, when the pharmacy sells inside only: the position read at confirm time, and this device. */
  location?: SalePosition | null
  device?: string | null
}
export type CartResult = { ticket_id: string; total: number; change: number; stock: { medicine_id: string; quantity: number }[] }

/**
 * Any writing member. soldAt: a sale made earlier without a connection (7 days at most).
 * Errors: insufficient_stock, not_in_stock_list, price_required, price_not_allowed, discount_too_high,
 * method_not_enabled, payment_mismatch, invalid_cart, invalid_quantity, invalid_price, invalid_cash,
 * sale_location_required, location_stale, location_inaccurate, mock_location, outside_pharmacy (details = metres).
 */
export async function sellCart(sale: CartSale, soldAt?: string): Promise<CartResult> {
  const { data, error } = await client().rpc('sell_cart_here', {
    p_pharmacy_id: sale.pharmacyId,
    p_key: sale.key,
    p_items: sale.items,
    p_discount: sale.discount,
    p_payments: sale.payments,
    p_cash_received: sale.cashReceived,
    p_sold_at: soldAt ?? null,
    p_location: sale.location ?? null,
    p_device: sale.device ?? null,
  })
  if (error) failServer('sellCart', error)
  return data as CartResult
}

// ---------------------------------------------------------------------------- log and totals

export type TicketLine = {
  sale_id: string
  medicine_id: string
  name: string
  form: string | null
  quantity: number
  /** Registered price of one box at that moment (null: sale made before 050). */
  list_price: number | null
  /** Price of one box agreed for the line, before the ticket's discount. */
  unit_price: number | null
  /** What was paid for the line. */
  amount: number | null
  discount: number
  price_by: string | null
  expires_on: string | null
  unit_cost: number | null
  cost: number | null
  profit: number | null
  /** 067: boxes of this line already given back. */
  returned_quantity?: number
}
export type ReturnReason = 'changed_mind' | 'wrong_medicine' | 'wrong_quantity' | 'other'
export const RETURN_REASONS: ReturnReason[] = ['changed_mind', 'wrong_medicine', 'wrong_quantity', 'other']
export type ReturnRefund = { method: string; amount: number; customer?: string | null }
export type TicketReturn = {
  id: string
  at: string
  kind: 'cancel' | 'return'
  reason: ReturnReason | null
  total: number
  by: string | null
  in_period: boolean
  lines: { sale_id: string; name: string; form: string | null; quantity: number; amount: number; cost: number | null; profit: number | null }[]
  refunds: ReturnRefund[]
}
export type Ticket = {
  id: string
  sold_at: string
  seller_id: string | null
  seller: string | null
  source: 'sale' | 'reservation'
  total: number
  discount: number
  cash_received: number | null
  lines: TicketLine[]
  payments: { method: string; amount: number; reference: string | null; customer_id?: string | null; customer?: string | null }[]
  /** 052 (absent before it): may the signed-in member correct the payment method. */
  can_change_payment?: boolean
  /** The till of that day is closed: a change moves the recorded difference. */
  day_closed?: boolean
  /** Newest first. */
  payment_changes?: PaymentChange[]
  /** 067 (absent before it). Where the card sits in the list: the sale's time, or its return's when the sale is older than the period. */
  at?: string
  returned?: 'partial' | 'full' | null
  can_return?: boolean
  /** The till of the sale's day, or today's, is closed: the manager confirms. */
  return_needs_confirm?: boolean
  /** Oldest first. */
  returns?: TicketReturn[]
  /** 077 (absent before it): why the signed-in member may not change a price of this sale; null: he may. */
  price_refusal?: PriceRefusal | null
  /** Newest first. */
  price_changes?: PriceChange[]
  /** 078 (absent before it): the lines added after the sale, newest first. */
  additions?: ItemAddition[]
}
export type ItemAddition = {
  at: string
  by: string | null
  sale_id: string
  name: string
  quantity: number
  price: number
  old_total: number
  new_total: number
  closed_day: boolean
}
export type PriceRefusal = 'sale_not_found' | 'viewer_read_only' | 'not_your_sale' | 'sale_not_today' | 'sale_invoiced' | 'day_closed' | 'subscription_inactive'
export type PriceChange = {
  at: string
  by: string | null
  sale_id: string
  /** Price of one box. */
  old: number
  new: number
  old_total: number
  new_total: number
  closed_day: boolean
}
export type PaymentChange = {
  at: string
  by: string | null
  old: { method: string; amount: number; reference: string | null }[]
  new: { method: string; amount: number; reference: string | null }[]
  closed_day: boolean
}
export type TicketPage = { total_count: number; tickets: Ticket[] }
export type TicketFilter = { from: string; to: string; seller?: string | null; query?: string | null }

export const TICKETS_PAGE = 50

/** Newest first. A worker receives only his own, without purchase price or profit. */
export async function getSaleTickets(pharmacyId: string, f: TicketFilter, offset = 0, limit = TICKETS_PAGE): Promise<TicketPage> {
  const { data, error } = await client().rpc('sale_tickets', {
    p_pharmacy_id: pharmacyId,
    p_from: f.from,
    p_to: f.to,
    p_seller: f.seller ?? null,
    p_query: f.query?.trim() || null,
    p_limit: limit,
    p_offset: offset,
  })
  if (error) failServer('getSaleTickets', error)
  return data as TicketPage
}

/** Every ticket of the filter (Excel export). */
export async function getAllSaleTickets(pharmacyId: string, f: TicketFilter): Promise<Ticket[]> {
  const rows: Ticket[] = []
  for (;;) {
    const page = await getSaleTickets(pharmacyId, f, rows.length, 500)
    rows.push(...page.tickets)
    if (page.tickets.length < 500 || rows.length >= page.total_count) return rows
  }
}

/** 054: the log's totals, computed by the server with the filters of the list (never from the loaded cards). */
export type SalesLogTotals = {
  operations: number
  sales: number
  reservations: number
  total: number
  discounts: number
  /** Money with no recorded payment method. */
  unrecorded: number
  /** null for a worker. */
  profit: number | null
  methods: { method: string; amount: number }[]
  /** 055 (absent before it): the medicines matching the search, alone. null without a search; profit null for a worker. */
  matched?: { medicines: number; boxes: number; amount: number; profit: number | null } | null
  /** 067: given back in the period, already taken off `total`. */
  returns?: { count: number; amount: number }
  days: { day: string; operations: number; total: number; returns?: number }[]
}

export async function getSalesLogTotals(pharmacyId: string, f: TicketFilter, ids: string[] | null = null): Promise<SalesLogTotals> {
  const { data, error } = await client().rpc('sales_log_totals', {
    p_pharmacy_id: pharmacyId,
    p_from: f.from,
    p_to: f.to,
    p_seller: f.seller ?? null,
    p_query: f.query?.trim() || null,
    p_ids: ids,
  })
  if (error) failServer('getSalesLogTotals', error)
  return data as SalesLogTotals
}

export type PaymentSummary = {
  by: 'day' | 'month'
  operations: number
  total: number
  discounts: number
  /** Money of sales made before 050: no payment method was recorded. */
  unrecorded: number
  methods: { method: string; amount: number; payments: number }[]
  /** 067: given back in the period, already taken off `total` and the methods. */
  returns?: number
  periods: { period: string; operations: number; total: number; discounts: number; returns?: number; methods: Record<string, number> }[]
}

export async function getPaymentSummary(pharmacyId: string, from: string, to: string, by: 'day' | 'month'): Promise<PaymentSummary> {
  const { data, error } = await client().rpc('payment_summary', { p_pharmacy_id: pharmacyId, p_from: from, p_to: to, p_by: by })
  if (error) failServer('getPaymentSummary', error)
  return data as PaymentSummary
}

export type CashClose = {
  id: string
  closed_at: string
  by: string | null
  own_only: boolean
  note: string | null
  /** 081: the shift this closing counted; null = the whole day. */
  shift_no?: number | null
  lines: { method: string; expected: number; counted: number; difference: number }[]
  /** 053 (absent before it): sales this closing counted whose payment was corrected afterwards. */
  changed_ids?: string[]
  /** 067: sales this closing counted that were given back afterwards. */
  returned_ids?: string[]
}
/** own_only: a worker, who counts and closes his own sales. */
export type CashDay = {
  own_only: boolean
  /** Cash of the day paid to suppliers / received back from them (057), already counted in `expected`. */
  supplier_cash_out?: number
  supplier_cash_in?: number
  /** 062: what customers paid in cash that day. */
  customer_cash_in?: number
  /** 067: returned that day (all methods / cash), and cash back from cancelled purchase invoices. */
  returns_total?: number
  returns_cash?: number
  supplier_cash_void?: number
  expected: { method: string; amount: number }[]
  closes: CashClose[]
}

export async function getCashDay(pharmacyId: string, day: string): Promise<CashDay> {
  const { data, error } = await client().rpc('cash_day', { p_pharmacy_id: pharmacyId, p_day: day })
  if (error) failServer('getCashDay', error)
  return data as CashDay
}

/**
 * counted: cash, and the electronic methods where another amount was typed; the others count themselves (053).
 * Errors: invalid_closing, invalid_period, viewer_read_only.
 */
export async function closeCash(
  pharmacyId: string,
  day: string,
  counted: { method: string; counted: number }[],
  note: string,
  key: string,
): Promise<void> {
  const { error } = await client().rpc('close_cash', { p_pharmacy_id: pharmacyId, p_day: day, p_counted: counted, p_note: note || null, p_key: key })
  if (error) failServer('closeCash', error)
}

// ---------------------------------------------------------------------------- correcting a payment (052)

/**
 * Replaces the split of a recorded sale between methods; the total never changes. Needs a connection.
 * confirmClosed: the manager was told the day is closed.
 * Errors: sale_not_found, not_your_sale, sale_not_today, day_closed, day_closed_confirm, invalid_payment,
 * method_not_enabled, payment_mismatch, viewer_read_only, subscription_inactive.
 */
export async function changeSalePayments(pharmacyId: string, ticketId: string, payments: CartPayment[], confirmClosed: boolean): Promise<void> {
  const { error } = await client().rpc('change_sale_payments', {
    p_pharmacy_id: pharmacyId,
    p_ticket_id: ticketId,
    p_payments: payments,
    p_confirm_closed: confirmClosed,
  })
  if (error) failServer('changeSalePayments', error)
}

// ---------------------------------------------------------------------------- returns (067)

export type ReturnResult = { replayed: boolean; total: number; closes?: number; refunds: ReturnRefund[] }

/**
 * Gives boxes back, within 3 days of the sale for every role (088): items null = everything left on the sale. refundMethod null = as it was paid; a sale on credit
 * lowers the customer's debt first. `key` is chosen by the phone: sent twice, recorded once. Needs a connection.
 * Errors: return_not_allowed, not_your_sale, return_too_late, day_closed, day_closed_confirm, already_returned,
 * invalid_quantity (details = sale line id), invalid_payment, method_not_enabled, sale_not_found, viewer_read_only,
 * subscription_inactive.
 */
export async function returnSale(
  pharmacyId: string,
  input: {
    key: string
    ticketId: string
    items: { sale_id: string; quantity: number }[] | null
    reason: ReturnReason | null
    refundMethod: string | null
    confirmClosed: boolean
  },
): Promise<ReturnResult> {
  const { data, error } = await client().rpc('return_sale', {
    p_pharmacy_id: pharmacyId,
    p_key: input.key,
    p_ticket_id: input.ticketId,
    p_items: input.items,
    p_reason: input.reason,
    p_refund_method: input.refundMethod,
    p_confirm_closed: input.confirmClosed,
  })
  if (error) failServer('returnSale', error)
  return data as ReturnResult
}

/**
 * 077. The price of one box of a sold line: the seller on their own sales, the owner / co-owner on any; only on a
 * sale of today (088). Totals, profit,
 * the money of the sale and the customer's debt follow; the quantity does not change.
 * Errors: invalid_price, sale_not_found, not_your_sale, sale_not_today, sale_invoiced, day_closed, day_closed_confirm, line_returned,
 * price_changed, sale_returned, credit_not_allowed, debt_already_paid, sale_linked_gti, payment_mismatch,
 * debt_not_counted (079), viewer_read_only, subscription_inactive.
 */
export async function changeSalePrice(
  pharmacyId: string,
  input: { saleId: string; oldPrice: number; newPrice: number; confirmClosed: boolean },
): Promise<{ changed: boolean; total: number; closes: number }> {
  const { data, error } = await client().rpc('change_sale_price', {
    p_pharmacy_id: pharmacyId,
    p_sale_id: input.saleId,
    p_old_price: input.oldPrice,
    p_new_price: input.newPrice,
    p_confirm_closed: input.confirmClosed,
  })
  if (error) failServer('changeSalePrice', error)
  return data as { changed: boolean; total: number; closes: number }
}

/**
 * 078. One more line on a sale already made, with the rights of a price change. The boxes leave the stock and the
 * money follows as in changeSalePrice. key: chosen by the app, the same one sent twice adds once.
 * Errors: those of changeSalePrice, and sale_cancelled, too_many_lines, insufficient_stock, not_in_stock_list,
 * price_required, debt_not_counted, customer_not_found, and the location errors of sellCart.
 */
export async function addSaleItem(
  pharmacyId: string,
  input: {
    key: string
    ticketId: string
    medicineId: string
    quantity: number
    unitPrice: number
    confirmClosed: boolean
    location: SalePosition | null
    device: string | null
  },
): Promise<{ added: boolean; total: number; closes: number }> {
  const { data, error } = await client().rpc('add_sale_item', {
    p_pharmacy_id: pharmacyId,
    p_key: input.key,
    p_ticket_id: input.ticketId,
    p_medicine_id: input.medicineId,
    p_quantity: input.quantity,
    p_unit_price: input.unitPrice,
    p_confirm_closed: input.confirmClosed,
    p_location: input.location,
    p_device: input.device,
  })
  if (error) failServer('addSaleItem', error)
  return data as { added: boolean; total: number; closes: number }
}

/** Owner / co-owner. Errors: not_owner, invalid_input. */
export async function setReturnSettings(pharmacyId: string, workerCanReturn: boolean, hours: number): Promise<void> {
  const { error } = await client().rpc('set_return_settings', {
    p_pharmacy_id: pharmacyId,
    p_worker_can_return: workerCanReturn,
    p_hours: hours,
  })
  if (error) failServer('setReturnSettings', error)
}
