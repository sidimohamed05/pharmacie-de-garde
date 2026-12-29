import assert from 'node:assert/strict'
import { test } from 'node:test'
import { addedLine, priceDiff, priceErrorKey } from './priceDiff.ts'

test('a raised and a lowered price, the sale following by the difference', () => {
  const line = { quantity: 2, unit_price: 100, amount: 200 }
  assert.deepEqual(priceDiff(line, 240, 120), { amount: 240, delta: 40, total: 280 })
  assert.deepEqual(priceDiff(line, 240, 90), { amount: 180, delta: -20, total: 220 })
  assert.deepEqual(priceDiff(line, 240, 100), { amount: 200, delta: 0, total: 240 })
})

test('cents stay exact and an old ticket discount stays on the line', () => {
  assert.deepEqual(priceDiff({ quantity: 3, unit_price: 0.1, amount: 0.3 }, 0.3, 0.7), { amount: 2.1, delta: 1.8, total: 2.1 })
  assert.deepEqual(priceDiff({ quantity: 2, unit_price: 100, amount: 190 }, 190, 110), { amount: 210, delta: 20, total: 210 })
})

test('an added line, to the cent', () => {
  assert.deepEqual(addedLine(200, 3, 40), { amount: 120, total: 320 })
  assert.deepEqual(addedLine(0.3, 3, 0.1), { amount: 0.3, total: 0.6 })
})

test('a credit sale older than the opening balance has its own refusal message', () => {
  assert.equal(priceErrorKey('debt_not_counted'), 'beforeOpening')
  assert.equal(priceErrorKey('sale_returned'), 'returned')
  assert.equal(priceErrorKey('price_changed'), null)
})
