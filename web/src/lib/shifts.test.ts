import assert from 'node:assert/strict'
import { test } from 'node:test'
import { SHIFT_DEFAULTS, shiftRanges, validShifts } from './shifts.ts'

test('the proposed shifts are valid', () => {
  for (const starts of Object.values(SHIFT_DEFAULTS)) assert.equal(validShifts(starts, 60), true)
})

test('refused: order, spacing, delay, number', () => {
  assert.equal(validShifts(['16:00', '08:00'], 60), false)
  assert.equal(validShifts(['08:00', '08:30'], 0), false)
  assert.equal(validShifts(['08:00', '10:00'], 120), false)
  assert.equal(validShifts(['08:00', ''], 60), false)
  assert.equal(validShifts(['08:00'], 181), false)
  assert.equal(validShifts(['01:00', '05:00', '09:00', '13:00'], 60), false)
})

test('the day is covered from midnight to midnight', () => {
  assert.deepEqual(shiftRanges(['08:00', '16:00']), [
    { from: '00:00', to: '16:00' },
    { from: '16:00', to: '00:00' },
  ])
  assert.deepEqual(shiftRanges(['00:00']), [{ from: '00:00', to: '00:00' }])
})
