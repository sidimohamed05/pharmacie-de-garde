import assert from 'node:assert/strict'
import { test } from 'node:test'
import { parseInvoiceTable, rowCost } from './importInvoice.ts'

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
    free: 0,
    supplierCode: '3400930000000',
    publicPrice: null,
    cost: 400,
    costTotal: null,
    sale: null,
    saleTotal: null,
    expiry: '2028-06-30',
    lot: 'A12',
    discount: null,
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

test('« Remise »: percent from the header, the unit price kept and the discount apart', () => {
  const parsed = parseInvoiceTable(
    table([
      ['Désignation', 'Qté', 'PU', 'Remise %', 'Montant'],
      ['A', '10', '280,94', '5', '2668,93'],
      ['B', '2', '100', '', '200'],
    ]),
  )!
  assert.equal(parsed.discountKind, 'percent')
  assert.equal(parsed.discountGuessed, false)
  assert.deepEqual(rowCost(parsed.rows[0], parsed.discountKind), { total: null, unit: 280.94, discount: 5 })
  assert.deepEqual(rowCost(parsed.rows[1], parsed.discountKind), { total: 200, unit: 100, discount: null })
})

test('« Remise » without a sign: the totals tell an amount from a percentage', () => {
  const parsed = parseInvoiceTable(
    table([
      ['Désignation', 'Qté', 'PU', 'Remise', 'Total'],
      ['A', '4', '150,25', '1,50', '599,50'],
    ]),
  )!
  assert.equal(parsed.discountKind, 'amount')
  assert.equal(parsed.discountGuessed, false)
})

test('« Remise » that nothing explains is a guess; a total that disagrees is trusted', () => {
  const parsed = parseInvoiceTable(table([['Désignation', 'Qté', 'PU', 'Remise'], ['A', '4', '100', '10']]))!
  assert.deepEqual([parsed.discountKind, parsed.discountGuessed], ['percent', true])
  const odd = parseInvoiceTable(table([['Désignation', 'Qté', 'PU', 'Remise %', 'Montant'], ['A', '10', '100', '5', '800']]))!
  assert.deepEqual(rowCost(odd.rows[0], 'percent'), { total: 800, unit: 100, discount: null })
})
