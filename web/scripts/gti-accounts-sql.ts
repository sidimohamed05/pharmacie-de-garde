// Turns GTI's « Liste de comptes » into two files to paste into the Supabase SQL Editor (073). Run from web/:
//   node scripts/gti-accounts-sql.ts <pharmacy_id>
// The output holds real names and balances: it stays in private_data/ (ignored by git). Only counts are printed.
import { writeFileSync } from 'node:fs'
import readXlsxFile from 'read-excel-file/node'
import { parseGtiAccounts } from '../src/pro/parties/gtiAccountsParse.ts'

const dir = new URL('../../private_data/', import.meta.url)
const pharmacy = process.argv[2] ?? ''
if (!/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(pharmacy)) {
  console.error('usage: node scripts/gti-accounts-sql.ts <pharmacy_id>')
  process.exit(1)
}

const sheets = await readXlsxFile(new URL('listecomptes.xlsx', dir).pathname, { parseNumber: (s: string) => s })
const file = parseGtiAccounts(
  sheets.map(({ sheet, data }) => ({ title: sheet, rows: data.map((row) => row.map((c) => (c === null ? '' : String(c)))) })),
)
if (!file) {
  console.error('listecomptes.xlsx is not a complete « Liste de comptes » report')
  process.exit(1)
}

const rows = file.accounts.map(({ kind, name, phone, balance }) => ({ kind, name, phone, balance }))
let tag = 'gti'
const json = JSON.stringify(rows, null, 1)
while (json.includes(`$${tag}$`)) tag += 'x'
for (const [name, apply] of [['gti_accounts_1_preview.sql', false], ['gti_accounts_2_import.sql', true]] as const) {
  writeFileSync(
    new URL(name, dir),
    `select private.import_gti_accounts('${pharmacy}'::uuid, date '${file.date}', $${tag}$${json}$${tag}$::jsonb, ${apply});\n`,
    { mode: 0o600 },
  )
}
console.log({ date: file.date, ...file.counts, phones: file.accounts.filter((a) => a.phone).length })
