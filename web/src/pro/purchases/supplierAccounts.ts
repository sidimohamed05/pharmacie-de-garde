/*
 * « My numbers at the suppliers »: a CSV the pharmacist keeps (supplier ; my customer code ; terms as noted). The file
 * is read in the browser; columns are found by their names.
 */
import type { SupplierAccountRow } from '../../data'
import { cleanCell } from '../bgte/parse.ts'
import { latinDigits, normalize } from '../import/text.ts'
import type { Table } from '../import/types.ts'

const HEADERS = {
  name: ['fournisseur', 'nom fournisseur', 'grossiste', 'nom', 'supplier', 'المورد', 'اسم المورد'],
  number: ['code client pharmacie', 'code client', 'numero client', 'n client', 'compte client', 'customer number', 'رقم الزبون', 'رمز الزبون'],
  terms: ['conditions observees', 'conditions', 'conditions de paiement', 'echeance', 'terms', 'payment terms', 'شروط الدفع'],
}

/** « comptant », « crédit 30 jours », « 45j » … Unclear (nothing, or both) changes nothing. */
export function readTerms(text: string): Pick<SupplierAccountRow, 'terms' | 'credit_days'> {
  const t = latinDigits(text).toLowerCase()
  const cash = /comptant|cash|esp[eè]ces|نقد/.test(t)
  const days = /(\d{1,3})\s*(j\b|jrs?\b|jours?|days?|يوم|أيام)/.exec(t)
  const credit = /cr[ée]dit|credit|[àa] terme|دين|آجل/.test(t) || !!days
  if (cash === credit) return { terms: '', credit_days: null }
  if (cash) return { terms: 'cash', credit_days: null }
  const n = days ? Number(days[1]) : null
  return { terms: 'credit', credit_days: n && n >= 1 && n <= 365 ? n : null }
}

/** null: no line names a supplier column and at least one of the two others. */
export function parseSupplierAccounts(table: Table): SupplierAccountRow[] | null {
  for (let i = 0; i < Math.min(table.rows.length, 30); i++) {
    const titles = table.rows[i].map((c) => normalize(c ?? ''))
    const at = (list: string[]) => titles.findIndex((h) => list.some((s) => normalize(s) === h))
    const name = at(HEADERS.name)
    const number = at(HEADERS.number)
    const terms = at(HEADERS.terms)
    if (name < 0 || (number < 0 && terms < 0)) continue
    return table.rows
      .slice(i + 1)
      .map((row) => ({
        name: cleanCell(row[name]),
        customer_no: number < 0 ? '' : cleanCell(row[number]).slice(0, 40),
        ...readTerms(terms < 0 ? '' : cleanCell(row[terms])),
      }))
      .filter((r) => r.name !== '')
      .slice(0, 500)
  }
  return null
}
