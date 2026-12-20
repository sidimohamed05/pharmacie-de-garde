import type { CatalogMedicine, ImportBatchRow, ImportMatch, ImportMode } from '../../data'
import { normalize } from './text'
import type { FileRow } from './rows'
import { MAX_QUANTITY } from './types'

/** What the owner decided for a line. */
export type Decision = { kind: 'medicine'; medicine: CatalogMedicine } | { kind: 'new' } | { kind: 'skip' }

export type RowError = 'nameMissing' | 'nameInvalid' | 'textTooLong' | 'quantityMissing' | 'quantityInvalid' | 'quantityTooHigh'

export type ReviewRow = FileRow & {
  match: ImportMatch
  /** Null: a suggestion waiting for the owner. */
  decision: Decision | null
}

export function toReviewRow(row: FileRow, match: ImportMatch): ReviewRow {
  const decision: Decision | null =
    match.status === 'confirmed' ? { kind: 'medicine', medicine: match.candidates[0] } : match.status === 'new' ? { kind: 'new' } : null
  return { ...row, match, decision }
}

/** Problem that keeps the line out of the import (a skipped line has none). */
export function rowError(row: ReviewRow): RowError | null {
  if (row.decision?.kind === 'skip') return null
  if (!row.name && row.decision?.kind !== 'medicine') return 'nameMissing'
  if (row.decision?.kind !== 'medicine' && (row.name.length < 2 || row.name.length > 200)) return 'nameInvalid'
  if (row.dci.length > 200 || row.form.length > 200) return 'textTooLong'
  if (row.quantity === null) return row.quantityText ? 'quantityInvalid' : 'quantityMissing'
  return row.quantity > MAX_QUANTITY ? 'quantityTooHigh' : null
}

export type RowState = 'confirmed' | 'suggested' | 'new' | 'skipped' | 'error'

export function rowState(row: ReviewRow): RowState {
  if (rowError(row)) return 'error'
  if (!row.decision) return 'suggested'
  return row.decision.kind === 'medicine' ? 'confirmed' : row.decision.kind === 'new' ? 'new' : 'skipped'
}

export type PlanItem = {
  /** Several lines of the same medicine (two lots, two box sizes) are added together. */
  lines: number[]
  medicine: CatalogMedicine | null
  name: string
  form: string
  dci: string
  barcode: string
  quantity: number
  /** Quantity now; null = not in the stock list. */
  current: number | null
  result: number
}

export type Plan = {
  items: PlanItem[]
  added: number
  updated: number
  created: number
  errors: number
  skipped: number
  undecided: number
  merged: number
  /** Items whose total is above the limit: they block the import. */
  tooHigh: PlanItem[]
}

export function buildPlan(rows: ReviewRow[], stock: Map<string, number>, mode: ImportMode): Plan {
  const items: PlanItem[] = []
  const byKey = new Map<string, PlanItem>()
  const plan = { errors: 0, skipped: 0, undecided: 0, merged: 0 }
  for (const row of rows) {
    const state = rowState(row)
    if (state === 'error') plan.errors += 1
    else if (state === 'skipped') plan.skipped += 1
    else if (state === 'suggested') plan.undecided += 1
    if (!row.decision || row.decision.kind === 'skip' || state === 'error' || row.quantity === null) continue

    const medicine = row.decision.kind === 'medicine' ? row.decision.medicine : null
    // "New" although the code is known: the owner said the code is wrong, it must not be used.
    const barcode = !medicine && row.match.candidates.some((c) => c.barcode === row.barcode) ? '' : row.barcode
    const keys = medicine ? [medicine.id] : [`${normalize(row.name)}|${normalize(row.form)}`, ...(barcode ? [`code:${barcode}`] : [])]
    const found = keys.map((k) => byKey.get(k)).find((i) => i !== undefined)
    if (found) {
      found.quantity += row.quantity
      found.lines.push(row.line)
      found.barcode ||= barcode
      plan.merged += 1
      keys.forEach((k) => byKey.set(k, found))
      continue
    }
    const item: PlanItem = {
      lines: [row.line],
      medicine,
      name: medicine?.name ?? row.name,
      form: medicine?.form ?? row.form,
      dci: row.dci,
      barcode,
      quantity: row.quantity,
      current: medicine ? (stock.get(medicine.id) ?? null) : null,
      result: 0,
    }
    items.push(item)
    keys.forEach((k) => byKey.set(k, item))
  }
  for (const i of items) i.result = i.quantity + (mode === 'add' ? (i.current ?? 0) : 0)
  return {
    ...plan,
    items,
    added: items.filter((i) => i.current === null).length,
    updated: items.filter((i) => i.current !== null).length,
    created: items.filter((i) => !i.medicine).length,
    tooHigh: items.filter((i) => i.result > MAX_QUANTITY),
  }
}

export const BATCH_SIZE = 200

export function toBatches(items: PlanItem[]): ImportBatchRow[][] {
  const rows = items.map((i): ImportBatchRow => {
    const barcode = i.barcode || null
    return i.medicine
      ? { medicine_id: i.medicine.id, barcode, quantity: i.quantity }
      : { name: i.name, dci: i.dci || null, form: i.form || null, barcode, quantity: i.quantity }
  })
  return Array.from({ length: Math.ceil(rows.length / BATCH_SIZE) }, (_, b) => rows.slice(b * BATCH_SIZE, (b + 1) * BATCH_SIZE))
}
