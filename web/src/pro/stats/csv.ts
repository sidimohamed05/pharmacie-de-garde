import type { SaleRow } from '../../data'

/** One CSV field: quoted when needed; a leading = + - @ is neutralised (spreadsheet formulas). */
function field(value: string | number | null): string {
  if (value === null) return ''
  let s = String(value)
  if (/^[=+\-@\t\r]/.test(s)) s = `'${s}`
  return /[",;\n\r]/.test(s) ? `"${s.replace(/"/g, '""')}"` : s
}

/**
 * Sales of a period as CSV (UTF-8 with BOM, so Excel shows Arabic correctly; comma separator;
 * decimal point; date and time in Nouakchott = UTC).
 */
export function salesCsv(rows: SaleRow[], headers: string[], sourceLabel: Record<SaleRow['source'], string>, noPrice: string): Blob {
  const lines = [headers.map(field).join(',')]
  for (const r of rows) {
    const at = new Date(r.sold_at).toISOString()
    lines.push(
      [
        at.slice(0, 10),
        at.slice(11, 16),
        r.name,
        r.form ?? '',
        r.quantity,
        r.unit_price === null ? noPrice : r.unit_price.toFixed(2),
        r.amount === null ? '' : r.amount.toFixed(2),
        sourceLabel[r.source],
        r.seller ?? '',
        r.unit_cost === null ? '' : r.unit_cost.toFixed(2),
        r.cost === null ? '' : r.cost.toFixed(2),
        r.profit === null ? '' : r.profit.toFixed(2),
      ]
        .map(field)
        .join(','),
    )
  }
  return new Blob(['\ufeff', lines.join('\r\n'), '\r\n'], { type: 'text/csv;charset=utf-8' })
}
