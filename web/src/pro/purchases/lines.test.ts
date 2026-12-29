import { DEFAULT_RULES } from '../bgte/rule.ts'
import assert from 'node:assert/strict'
import { test } from 'node:test'
import { parseAmount, parseUnitCost } from '../../lib/amount.ts'
import { parseExpiry } from '../../lib/expiry.ts'
import { invoiceRole, parseInvoiceTable } from './importInvoice.ts'
import { figuresOf, mergeLines, newLine, toServer, type EditLine, withRule, withoutCost } from './lines.ts'

const line = (patch: Partial<EditLine>): EditLine => ({ ...newLine({ medicineId: 'm1', name: 'X' }), ...patch })
const unit = (text: string) => ({ text, per: 'unit' as const })

test('number formats of the invoices', () => {
  assert.equal(parseAmount('2 900,000'), 2900)
  assert.equal(parseAmount('10,000'), 10000)
  assert.equal(parseUnitCost('12,3456'), 12.3456)
  assert.equal(parseUnitCost('0,125'), 0.125)
  assert.equal(parseUnitCost('2 900,000'), 2900)
  assert.equal(parseUnitCost('1.250'), 1250)
})

test('date formats of the invoices', () => {
  assert.equal(parseExpiry('05/03/27'), '2027-03-05')
  assert.equal(parseExpiry('05-03-27'), '2027-03-05')
  assert.equal(parseExpiry('02/2028'), '2028-02-29')
  assert.equal(parseExpiry('05/03/2027'), '2027-03-05')
})

test('free boxes enter the stock and lower the cost of a box', () => {
  const l = line({ quantity: '10', free: '2', cost: unit('12,3456') })
  assert.deepEqual(figuresOf(l), { quantity: 12, costTotal: 123.46, saleUnit: null })
  const sent = toServer(l)
  assert.equal(sent.quantity, 12)
  assert.equal(sent.free_quantity, 2)
  assert.equal(sent.cost_total, 123.46)
})

test('a line at price 0 of the same medicine and batch joins as free boxes', () => {
  const { lines, merged } = mergeLines([line({ quantity: '10', cost: unit('100'), lot: 'A1' }), line({ quantity: '2', cost: unit('0'), lot: 'a1' })])
  assert.equal(merged, 1)
  assert.equal(lines[0].quantity, '10')
  assert.equal(lines[0].free, '2')
  assert.equal(toServer(lines[0]).cost_total, 1000)
  assert.equal(toServer(lines[0]).quantity, 12)
})

test('two paid lines of one batch add up; another batch stays apart', () => {
  const { lines, merged } = mergeLines([
    line({ quantity: '3', cost: unit('10'), lot: 'A1' }),
    line({ quantity: '2', cost: unit('20'), lot: 'A1' }),
    line({ quantity: '1', cost: unit('10'), lot: 'B2' }),
    line({ quantity: '1', cost: unit('10') }),
    line({ quantity: '1', cost: unit('10') }),
  ])
  assert.equal(merged, 1)
  assert.equal(lines.length, 4)
  assert.equal(toServer(lines[0]).cost_total, 70)
  assert.equal(toServer(lines[0]).quantity, 5)
})

test('import: a free column, a price-0 line, old ouguiya columns ignored', () => {
  assert.equal(invoiceRole('PU A-UM'), null)
  assert.equal(invoiceRole('Montant A UM'), null)
  const parsed = parseInvoiceTable({
    title: '',
    rows: [
      ['Réf', 'Désignation', 'Qté', 'UG', 'PU A-UM', 'PU', 'PVP'],
      ['AB12', 'X 500', '10', '1', '990', '9,9999', '15'],
      ['AB12', 'X 500', '2', '', '0', '0', ''],
    ],
  })!
  assert.deepEqual(
    parsed.rows.map((r) => [r.quantity, r.free, r.cost, r.supplierCode, r.publicPrice]),
    [
      [10, 1, 9.9999, 'AB12', 15],
      [0, 2, null, 'AB12', null],
    ],
  )
})

test('the margin rule replaces the current price once there is a purchase price, never a typed one', () => {
  const line = { ...newLine({ medicineId: 'm', name: 'A', price: 120 }), quantity: '2' }
  const costed = (text: string) => withRule({ ...line, cost: { text, per: 'unit' } }, DEFAULT_RULES).sale.text
  assert.equal(costed(''), '120')
  assert.equal(costed('100'), '125')
  assert.equal(costed('200'), '230')
  const typed = { ...line, cost: { text: '100', per: 'unit' as const }, sale: { text: '150', per: 'unit' as const }, saleAuto: false }
  assert.equal(withRule(typed, DEFAULT_RULES).sale.text, '150')
})

test('a line without a purchase price is approved at cost 0; its draft keeps it empty', () => {
  const sent = toServer({ ...newLine({ medicineId: 'm', name: 'A' }), quantity: '3', discount: { kind: 'amount', text: '5' } })
  assert.equal(sent.cost_total, null)
  const approved = withoutCost(sent)
  assert.deepEqual([approved.cost_total, approved.discount_kind, approved.discount_value, approved.quantity, approved.free_quantity], [0, null, null, 3, 0])
})
