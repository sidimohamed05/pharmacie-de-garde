import { client, failServer } from './client'

/*
 * Pharmacist side, owner only (027): sales statistics of the pharmacy. Days are calendar days
 * in Nouakchott ('YYYY-MM-DD', both included, at most 366). Amounts in MRU.
 * Server refusals: not_owner, invalid_period (DataError 'rejected', message = the key).
 */

export type StatsTotals = {
  /** Only sales with a price (unit price of the moment of the sale). */
  revenue: number
  sales: number
  boxes: number
  /** Sales recorded without a price (medicine without a sale price, reservations collected before 027). */
  unpriced_sales: number
  unpriced_boxes: number
}

export type StatsMedicine = {
  medicine_id: string
  name: string
  form: string | null
  boxes: number
  sales: number
  revenue: number
  unpriced_sales: number
  rank: number
}

/** Profit of the period (036): the owner only; sales without a purchase price are left out and counted apart. */
export type StatsProfit = {
  /** Revenue of the sales that have both prices − their cost. */
  profit: number
  revenue: number
  cost: number
  /** profit / revenue, in %; null when no sale has both prices. */
  margin_pct: number | null
  costed_sales: number
  uncosted_sales: number
}

export type StatsProfitable = { medicine_id: string; name: string; form: string | null; boxes: number; profit: number; rank: number }

export type StatsBucket = { sales: number; boxes: number; revenue: number }
export type StatsDay = StatsBucket & { day: string }
export type StatsHour = StatsBucket & { hour: number }

export type StatsMember = { user_id: string | null; name: string | null; sales: number; boxes: number; revenue: number }

export type StatsStockItem = { medicine_id: string; name: string; form: string | null; quantity: number }

export type PharmacyStats = {
  period: { from: string; to: string; days: number }
  /** When sales started being recorded (027): scanned sales of before are unknown. */
  recorded_since: string
  /** 067: given back in the period, already taken off every figure. */
  returns?: { count: number; boxes: number; amount: number }
  totals: StatsTotals
  /** The period of the same length just before (yesterday for « today »). */
  previous: { from: string; to: string; revenue: number; sales: number; boxes: number }
  top_by_boxes: StatsMedicine[]
  /** Medicines with a revenue only. */
  top_by_revenue: StatsMedicine[]
  /** Owner only (036); null for anyone else. */
  profit: StatsProfit | null
  top_by_profit: StatsProfitable[] | null
  /** Every day of the period, zeros included. */
  by_day: StatsDay[]
  /** 0–23, Nouakchott time. */
  by_hour: StatsHour[]
  /** Reservations created in the period, by status now. */
  reservations: { total: number; collected: number; cancelled: number; expired: number; rejected: number; open: number }
  by_member: StatsMember[]
  /** Now, whatever the period. `items`: out first, at most 20. */
  stock: { low_threshold: number; out: number; low: number; unpriced: number; items: StatsStockItem[] }
}

export async function getPharmacyStats(pharmacyId: string, from: string, to: string): Promise<PharmacyStats> {
  const { data, error } = await client().rpc('pharmacy_stats', { p_pharmacy_id: pharmacyId, p_from: from, p_to: to })
  if (error) failServer('getPharmacyStats', error)
  return data as PharmacyStats
}

export type SaleRow = {
  sale_id: string
  sold_at: string
  medicine_id: string
  name: string
  form: string | null
  quantity: number
  /** Null: sold without a price. */
  unit_price: number | null
  amount: number | null
  /** 'return' (067): negative boxes and amount, dated the day of the return. */
  source: 'sale' | 'reservation' | 'return'
  seller: string | null
  /** Owner only (036): purchase price per box, cost and profit of the sale; null when unknown. */
  unit_cost: number | null
  cost: number | null
  profit: number | null
}

const PAGE = 1000 // the API never returns more rows at once

/** Every sale of the period, oldest first (CSV export). */
export async function getPharmacySales(pharmacyId: string, from: string, to: string): Promise<SaleRow[]> {
  const rows: SaleRow[] = []
  for (;;) {
    const { data, error } = await client()
      .rpc('pharmacy_sales', { p_pharmacy_id: pharmacyId, p_from: from, p_to: to })
      .order('sold_at')
      .order('sale_id')
      .range(rows.length, rows.length + PAGE - 1)
    if (error) failServer('getPharmacySales', error)
    const page = (data as SaleRow[] | null) ?? []
    rows.push(...page)
    if (page.length < PAGE) return rows
  }
}

// ---------------------------------------------------------------------------- group dashboard (040)

export type PharmacyState = 'none' | 'trial' | 'active' | 'grace' | 'expired' | 'suspended'

/**
 * One pharmacy of the account for a period. Without paid access (`has_access` false) every figure is null:
 * the pharmacy is listed with its state only. Money (revenue, profit, cost) is null for a worker.
 */
export type GroupRow = {
  pharmacy_id: string
  name: string
  quartier: string | null
  role: 'owner' | 'co_owner' | 'worker' | 'viewer'
  state: PharmacyState
  has_access: boolean
  subscription_ends_at: string | null
  is_open: boolean
  sales: number | null
  boxes: number | null
  revenue: number | null
  profit: number | null
  cost: number | null
  uncosted_sales: number | null
  reservations: number | null
  reservations_collected: number | null
  low_stock: number | null
  out_stock: number | null
  expiring_soon: number | null
  expired: number | null
  present_now: number | null
  /** 067: amount given back in the period, already taken off revenue. */
  returns?: number | null
}

/** Every active pharmacy of the account, best profit first (the server sorts). Days: 'YYYY-MM-DD', 366 at most. */
export async function getGroupSummary(from: string, to: string): Promise<GroupRow[]> {
  const { data, error } = await client().rpc('pharmacies_group_summary', { p_from: from, p_to: to })
  if (error) failServer('getGroupSummary', error)
  return (data as GroupRow[] | null) ?? []
}

/** One line of the read-only sales log. Purchase price, cost and profit are null for a worker. */
export type Transaction = {
  sale_id: string
  sold_at: string
  medicine_id: string
  name: string
  form: string | null
  quantity: number
  unit_price: number | null
  amount: number | null
  source: 'sale' | 'reservation'
  seller_id: string | null
  seller: string | null
  unit_cost: number | null
  cost: number | null
  profit: number | null
  total_count: number
}

export type TransactionFilter = { from: string; to: string; seller?: string | null; query?: string | null }

export const TRANSACTIONS_PAGE = 100

/** Newest first. `total_count` (same on every row) = all the rows of the filter. Errors: not_member, subscription_inactive. */
export async function getTransactions(pharmacyId: string, f: TransactionFilter, offset = 0, limit = TRANSACTIONS_PAGE): Promise<Transaction[]> {
  const { data, error } = await client().rpc('pharmacy_transactions', {
    p_pharmacy_id: pharmacyId,
    p_from: f.from,
    p_to: f.to,
    p_seller: f.seller ?? null,
    p_query: f.query?.trim() || null,
    p_limit: limit,
    p_offset: offset,
  })
  if (error) failServer('getTransactions', error)
  return (data as Transaction[] | null) ?? []
}

/** Expiry date of the box sold, by sale id (049). Sales of undated boxes are absent. */
export async function getSaleExpiries(pharmacyId: string, saleIds: string[]): Promise<Map<string, string>> {
  const out = new Map<string, string>()
  for (let i = 0; i < saleIds.length; i += 500) {
    const { data, error } = await client().rpc('sale_expiries', { p_pharmacy_id: pharmacyId, p_sale_ids: saleIds.slice(i, i + 500) })
    if (error) failServer('getSaleExpiries', error)
    for (const r of (data as { sale_id: string; expires_on: string }[] | null) ?? []) out.set(r.sale_id, r.expires_on)
  }
  return out
}

/** Every line of the filter (Excel export), 500 at a time. */
export async function getAllTransactions(pharmacyId: string, f: TransactionFilter): Promise<Transaction[]> {
  const rows: Transaction[] = []
  for (;;) {
    const page = await getTransactions(pharmacyId, f, rows.length, 500)
    rows.push(...page)
    if (page.length < 500 || rows.length >= (page[0]?.total_count ?? 0)) return rows
  }
}

export type Seller = { user_id: string; name: string | null; sales: number }

export async function getSellers(pharmacyId: string, from: string, to: string): Promise<Seller[]> {
  const { data, error } = await client().rpc('pharmacy_sellers', { p_pharmacy_id: pharmacyId, p_from: from, p_to: to })
  if (error) failServer('getSellers', error)
  return (data as Seller[] | null) ?? []
}
