import type { Table } from '../import/types'

/*
 * GTI's « Liste de comptes »: one account per line (« code - name », phone, totals, debit / credit balance).
 * Only suppliers and customers with a balance in the expected direction are kept; the rest is counted, never
 * guessed. Not the payments follow-up: that one is gtiParse.ts.
 */

export type GtiAccount = {
  kind: 'supplier' | 'customer'
  code: string
  name: string
  /** +222XXXXXXXX, or '' when the cell holds no Mauritanian number. */
  phone: string
  balance: number
}

export type GtiAccountCounts = {
  lines: number
  suppliers: number
  customers: number
  /** Accounting and payment-method accounts. */
  excluded: number
  /** A class 4 account whose balance is zero. */
  zero: number
  /** A supplier who owes us, or a customer in credit: not imported (the opening balance cannot be negative). */
  oppositeSupplier: number
  oppositeCustomer: number
  /** Outside class 4 and not in the excluded list: left to the owner. */
  unlisted: number
}

export type GtiAccountsFile = { date: string; accounts: GtiAccount[]; counts: GtiAccountCounts }

const plain = (text: string) =>
  text
    .normalize('NFD')
    .replace(/[̀-ͯ]/g, '')
    .toLowerCase()
    .trim()

/*
 * Accounting accounts and the wallets 410001–410005. Any other account of class 4 (third parties) that the two
 * prefixes below do not name is a party too: a credit balance makes it a supplier, a debit balance a customer.
 */
const EXCLUDED = [/^101$/, /^40$/, /^560[12]$/, /^600$/, /^700$/, /^650/, /^776/, /^890/, /^488/, /^41000[1-5]$/]
const SUPPLIER = /^401\d{3}$/
const CUSTOMER = /^(41\d{4}|420\d{3}|4201)$/

function amount(text: string): number {
  const compact = text.replace(/\s/g, '')
  const value = Number(compact.includes('.') ? compact.replace(/,/g, '') : compact.replace(',', '.'))
  return Number.isFinite(value) ? Math.round(value * 100) / 100 : 0
}

function phone(text: string): string {
  const compact = text.replace(/[\s.-]/g, '')
  const m = /^(?:\+222|00222)?([234]\d{7})$/.exec(compact)
  return m ? `+222${m[1]}` : ''
}

/** The day the report was printed (« Date de tirage : 05/03/2026 … »), as YYYY-MM-DD. */
function printedOn(rows: string[][]): string | null {
  for (const cells of rows) {
    if (!cells.some((c) => plain(c).startsWith('date de tirage'))) continue
    for (const cell of cells) {
      const day = /(\d{2})\/(\d{2})\/(\d{4})/.exec(cell)
      if (day) return `${day[3]}-${day[2]}-${day[1]}`
      const iso = /^\d{4}-\d{2}-\d{2}/.exec(cell)
      if (iso) return iso[0]
    }
  }
  return null
}

function readSheet(table: Table): GtiAccountsFile | null {
  const headings = {
    label: /^intitule/,
    phone: /^telephone/,
    debit: /^solde debiteur/,
    credit: /^solde crediteur/,
  }
  let header = -1
  const col = { label: -1, phone: -1, debit: -1, credit: -1 }
  for (let line = 0; line < Math.min(40, table.rows.length) && header < 0; line++) {
    const cells = table.rows[line].map(plain)
    for (const key of Object.keys(col) as (keyof typeof col)[]) col[key] = cells.findIndex((c) => headings[key].test(c))
    if (Object.values(col).every((i) => i >= 0)) header = line
  }
  const date = printedOn(table.rows.slice(0, Math.max(header, 0)))
  if (header < 0 || !date) return null

  const accounts: GtiAccount[] = []
  const counts: GtiAccountCounts = {
    lines: 0, suppliers: 0, customers: 0, excluded: 0, zero: 0,
    oppositeSupplier: 0, oppositeCustomer: 0, unlisted: 0,
  }
  for (const cells of table.rows.slice(header + 1)) {
    const m = /^\s*(\d+)\s*-\s*(.*)$/s.exec(cells[col.label] ?? '')
    if (!m) continue // blank lines and the page footer
    counts.lines++
    const code = m[1]
    const name = m[2].replace(/\s+/g, ' ').trim()
    const debit = amount(cells[col.debit] ?? '')
    const credit = amount(cells[col.credit] ?? '')
    if (EXCLUDED.some((r) => r.test(code))) {
      counts.excluded++
      continue
    }
    if (!code.startsWith('4')) {
      counts.unlisted++
      continue
    }
    const kind = SUPPLIER.test(code) ? 'supplier' : CUSTOMER.test(code) ? 'customer' : credit > debit ? 'supplier' : 'customer'
    // Positive: what we owe a supplier / what a customer owes us.
    const balance = Math.round((kind === 'supplier' ? credit - debit : debit - credit) * 100) / 100
    if (balance === 0) counts.zero++
    else if (balance < 0) counts[kind === 'supplier' ? 'oppositeSupplier' : 'oppositeCustomer']++
    else {
      counts[kind === 'supplier' ? 'suppliers' : 'customers']++
      accounts.push({ kind, code, name, phone: phone(cells[col.phone] ?? ''), balance })
    }
  }
  // « Nombre de comptes : N »: a file read only in part is refused.
  const declared = table.rows
    .slice(0, header)
    .flat()
    .map((c) => /^nombre de comptes\s*:\s*(\d+)/.exec(plain(c))?.[1])
    .find(Boolean)
  if (declared && Number(declared) !== counts.lines) return null
  return { date, accounts, counts }
}

export function parseGtiAccounts(tables: Table[]): GtiAccountsFile | null {
  for (const table of tables) {
    const file = readSheet(table)
    if (file) return file
  }
  return null
}
