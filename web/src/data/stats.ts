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
  source: 'sale' | 'reservation'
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
