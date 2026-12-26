import assert from 'node:assert/strict'
import { test } from 'node:test'
import { costTotalOf, invoiceTotals, lineDiscount, parseQuantity, priceSides, saleUnitOf } from './calc.ts'

test('totals typed: 10 boxes, 4000 and 5000 give 400 and 500 a box', () => {
  assert.deepEqual(priceSides(10, { text: '4000', per: 'total' }), { unit: '400', total: '4000' })
  assert.equal(saleUnitOf(10, { text: '5000', per: 'total' }), 500)
  const t = invoiceTotals([{ quantity: 10, costTotal: 4000, saleUnit: 500 }], 0)
  assert.equal(t.profit, 1000)
  assert.equal((t.profit / t.total) * 100, 25)
})

test('unit typed: the total follows', () => {
  assert.deepEqual(priceSides(10, { text: '400', per: 'unit' }), { unit: '400', total: '4000' })
  assert.equal(costTotalOf(3, { text: '12,50', per: 'unit' }), 37.5)
})

test('a typed total stays exact', () => {
  assert.equal(costTotalOf(3, { text: '1000', per: 'total' }), 1000)
  assert.equal(priceSides(3, { text: '1000', per: 'total' }).unit, '333.33')
})

test('nothing is worked out without a quantity or a number', () => {
  assert.deepEqual(priceSides(null, { text: '400', per: 'unit' }), { unit: '400', total: '' })
  assert.equal(costTotalOf(10, { text: '', per: 'unit' }), null)
  assert.equal(saleUnitOf(null, { text: '500', per: 'total' }), null)
  assert.equal(parseQuantity('0'), null)
  assert.equal(parseQuantity('12'), 12)
})

test('the discount is shared into the profit; unpriced lines are counted apart', () => {
  const t = invoiceTotals(
    [
      { quantity: 10, costTotal: 4000, saleUnit: 500 },
      { quantity: 2, costTotal: 1000, saleUnit: null },
    ],
    500,
  )
  assert.equal(t.subtotal, 5000)
  assert.equal(t.total, 4500)
  assert.equal(t.profit, 1400)
  assert.equal(t.unpriced, 1)
  assert.equal(t.boxes, 12)
})

test('line discount: percent or amount, to the cent', () => {
  assert.equal(costTotalOf(10, { text: '280.94', per: 'unit' }), 2809.4)
  assert.equal(lineDiscount(2809.4, { kind: 'percent', text: '5' }).net, 2668.93)
  assert.equal(lineDiscount(601, { kind: 'amount', text: '1,50' }).net, 599.5)
  assert.equal(lineDiscount(601, { kind: 'amount', text: '602' }).invalid, true)
  assert.equal(lineDiscount(601, { kind: 'percent', text: '101' }).invalid, true)
  assert.deepEqual(lineDiscount(601, { kind: 'percent', text: '' }), { value: null, net: 601, invalid: false })
})
