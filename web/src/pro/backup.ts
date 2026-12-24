import { getMedicineBatches, getMembers, getPharmacyCatalog, getPharmacySales, getStock, getStockExpirySummary, getTeamPhones, type StockBatch } from '../data'
import { buildWorkbook, type Sheet } from '../lib/xlsx'

/** Words of the file, in the app's language (i18n `backup`, and the sales headers of `stats`). */
export type BackupLabels = {
  stock: { sheet: string; headers: string[] }
  batches: { sheet: string; headers: string[]; expired: string; soon: string; ok: string }
  sales: { sheet: string; headers: string[]; sale: string; reservation: string }
  team: { sheet: string; headers: string[]; owner: string; coOwner: string; worker: string; active: string; pending: string }
  rightToLeft: boolean
}

/** Longest period the server accepts for sales (pharmacy_sales). */
export const MAX_BACKUP_DAYS = 366

/**
 * The owner's backup as one Excel file: the stock, the sales of the chosen period, the team.
 * Everything is read through the owner's own session (RLS and the owner-only RPCs apply as usual).
 */
export async function buildBackup(pharmacyId: string, period: { from: string; to: string }, labels: BackupLabels): Promise<Blob> {
  const [stock, summary, catalog, sales, members, phones] = await Promise.all([
    getStock(pharmacyId),
    getStockExpirySummary(pharmacyId),
    getPharmacyCatalog(pharmacyId),
    getPharmacySales(pharmacyId, period.from, period.to),
    getMembers(pharmacyId),
    getTeamPhones(pharmacyId),
  ])
  // The stock list only has shared barcodes; the catalog also has the pharmacy's own.
  const barcodes = new Map(catalog.map((m) => [m.id, m.barcode]))
  const rtl = labels.rightToLeft

  const stockSheet: Sheet = {
    name: labels.stock.sheet,
    headers: labels.stock.headers,
    rows: stock.map((i) => [
      i.medicine.name,
      i.medicine.form,
      i.medicine.dci,
      i.medicine.holder ?? null,
      i.medicine.barcode ?? barcodes.get(i.medicine_id) ?? null,
      i.quantity,
      i.sale_price,
      Math.max(0, i.quantity - (summary.get(i.medicine_id)?.dated ?? 0)),
      summary.get(i.medicine_id)?.expired ?? 0,
    ]),
    textColumns: [4],
    rightToLeft: rtl,
  }
  // Dated batches, medicine by medicine (a few at a time: this is a phone on a mobile connection).
  const dated = stock.filter((i) => (summary.get(i.medicine_id)?.dated ?? 0) > 0)
  const found: { item: (typeof stock)[number]; batches: StockBatch[] }[] = []
  for (let at = 0; at < dated.length; at += 6) {
    const part = dated.slice(at, at + 6)
    const loaded = await Promise.all(part.map((item) => getMedicineBatches(pharmacyId, item.medicine_id)))
    part.forEach((item, k) => found.push({ item, batches: loaded[k] }))
  }
  const stateText = { expired: labels.batches.expired, soon: labels.batches.soon, ok: labels.batches.ok }
  const batchesSheet: Sheet = {
    name: labels.batches.sheet,
    headers: labels.batches.headers,
    rows: found.flatMap(({ item, batches }) =>
      batches.map((b) => [item.medicine.name, item.medicine.form, b.quantity, b.expires_on, b.batch_no, stateText[b.state], b.unit_cost]),
    ),
    textColumns: [4],
    rightToLeft: rtl,
  }
  const salesSheet: Sheet = {
    name: labels.sales.sheet,
    headers: labels.sales.headers,
    rows: sales.map((r) => {
      const at = new Date(r.sold_at).toISOString() // Nouakchott = UTC
      return [
        at.slice(0, 10),
        at.slice(11, 16),
        r.name,
        r.form,
        r.quantity,
        r.unit_price,
        r.amount,
        r.source === 'sale' ? labels.sales.sale : labels.sales.reservation,
        r.seller,
        r.unit_cost,
        r.cost,
        r.profit,
      ]
    }),
    rightToLeft: rtl,
  }
  const teamSheet: Sheet = {
    name: labels.team.sheet,
    headers: labels.team.headers,
    rows: members.map((m) => [
      m.profile?.full_name ?? null,
      m.profile?.email ?? null,
      phones.get(m.user_id)?.phone ?? null,
      m.role === 'owner' ? labels.team.owner : m.role === 'co_owner' ? labels.team.coOwner : labels.team.worker,
      m.status === 'active' ? labels.team.active : labels.team.pending,
      m.created_at.slice(0, 10),
    ]),
    textColumns: [2],
    rightToLeft: rtl,
  }
  return buildWorkbook([stockSheet, batchesSheet, salesSheet, teamSheet])
}
