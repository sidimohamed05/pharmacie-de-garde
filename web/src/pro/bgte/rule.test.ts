import assert from 'node:assert/strict'
import { test } from 'node:test'
import { DEFAULT_RULES, suggestSalePrice, type RoundingMode } from './rule.ts'

const by = (rounding_mode: RoundingMode) => ({ ...DEFAULT_RULES, rounding_mode })

test('25 % under 200, 15 % from 200, nearest ouguiya (as the server)', () => {
  assert.deepEqual(
    [100, 199.99, 200, 280.94, 0.2].map((p) => suggestSalePrice(p)),
    [125, 250, 230, 323, 1],
  )
  assert.equal(suggestSalePrice(90), 113)
  assert.equal(suggestSalePrice(null), null)
})

test('the other rounding methods', () => {
  assert.equal(suggestSalePrice(280.94, by('up5')), 325)
  assert.equal(suggestSalePrice(280.94, by('up10')), 330)
  assert.equal(suggestSalePrice(280.94, by('none')), 323.09)
  assert.equal(suggestSalePrice(200, by('up5')), 230)
})
