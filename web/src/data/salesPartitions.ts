import { client, failServer } from './client'

/*
 * Supervisor (029): the sales record is split by month, and each month needs its partition made in
 * advance (no cron). These say until when the months exist, and add more.
 * Server refusals: not_admin, invalid_months (DataError 'rejected', message = the key).
 */

export type SalesPartitions = {
  /** First day of the oldest month that has a partition ('YYYY-MM-DD'). */
  first_month: string | null
  /** First day of the last month covered without a gap from this one; null if this month is missing. */
  last_month: string | null
  /** Whole months after this one covered without a gap. */
  months_left: number
  /** Below this, the panel warns (6). */
  warn_below_months: number
  warning: boolean
  partitions: number
  /** Sales outside every month (kept, moved when their month is added). */
  default_rows: number
}

export async function getSalesPartitions(): Promise<SalesPartitions> {
  const { data, error } = await client().rpc('sales_partitions')
  if (error) failServer('getSalesPartitions', error)
  return data as SalesPartitions
}

/** Adds `months` months (1–120) after the last one. */
export async function addSalesPartitions(months: number): Promise<SalesPartitions & { created: number }> {
  const { data, error } = await client().rpc('add_sales_partitions', { p_months: months })
  if (error) failServer('addSalesPartitions', error)
  return data as SalesPartitions & { created: number }
}
