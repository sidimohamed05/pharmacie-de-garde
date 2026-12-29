import assert from 'node:assert/strict'
import { test } from 'node:test'
import { priceDiff } from './priceDiff.ts'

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
