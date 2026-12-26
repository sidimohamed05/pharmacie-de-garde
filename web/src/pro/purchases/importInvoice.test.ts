import assert from 'node:assert/strict'
import { test } from 'node:test'
import { parseInvoiceTable } from './importInvoice.ts'

const table = (rows: string[][]) => ({ title: '', rows })

test('columns found by name, « PU » is the purchase price, total lines left out', () => {
  const parsed = parseInvoiceTable(
    table([
      ['GROSSISTE X — Facture 12', '', '', '', '', ''],
      ['Code', 'Désignation', 'Qté', 'PU', 'Lot', 'Péremption'],
      ['3400930000000', 'DOLIPRANE 1000', '10', '400,00', 'A12', '06/2028'],
      ['', 'AMOXICILLINE 500', '5', '1 250', '', 'x'],
      ['', 'TOTAL', '15', '', '', ''],
    ]),
  )!
  assert.equal(parsed.rows.length, 2)
  assert.deepEqual(parsed.rows[0], {
    line: 3,
    name: 'DOLIPRANE 1000',
    form: '',
    codes: ['3400930000000'],
    quantity: 10,
    cost: 400,
    costTotal: null,
    sale: null,
    saleTotal: null,
    expiry: '2028-06-30',
    lot: 'A12',
  })
  assert.equal(parsed.rows[1].cost, 1250)
  assert.equal(parsed.skipped, 1)
  assert.equal(parsed.badDates, 1)
})

test('line total and sale price columns', () => {
  const parsed = parseInvoiceTable(
    table([
      ['Produit', 'Quantité', 'Montant', 'Prix de vente'],
      ['SIROP', '10', '4000', '500'],
    ]),
  )!
  assert.equal(parsed.rows[0].costTotal, 4000)
  assert.equal(parsed.rows[0].cost, null)
  assert.equal(parsed.rows[0].sale, 500)
})

test('a file without a quantity column is refused', () => {
  assert.equal(parseInvoiceTable(table([['Produit', 'Prix'], ['A', '1']])), null)
})
