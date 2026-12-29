import assert from 'node:assert/strict'
import { test } from 'node:test'
import { dayTotals, promptAt, refreshIn, SHIFT_DEFAULTS, shiftAt, shiftRanges, validShifts } from './shifts.ts'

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

const shift = (shift_no: number, from: number, to: number, sales: number, profit: number | null) => ({
  shift_no,
  from_at: `2026-01-05T${String(from).padStart(2, '0')}:00:00+00:00`,
  to_at: to === 24 ? '2026-01-06T00:00:00+00:00' : `2026-01-05T${to}:00:00+00:00`,
  operations: 1,
  sales,
  returns: 0,
  cash_expected: sales,
  profit,
})

test('the running shift opens first, another day its first', () => {
  const day = [shift(1, 0, 16, 0, 0), shift(2, 16, 24, 0, 0)]
  assert.equal(shiftAt(day, new Date('2026-01-05T16:00:00Z')), 2)
  assert.equal(shiftAt(day, new Date('2026-01-05T15:59:59Z')), 1)
  assert.equal(shiftAt(day, new Date('2026-02-01T18:00:00Z')), 1)
})

test('the day is the sum of its shifts, profit only when every shift gives it', () => {
  assert.deepEqual(dayTotals([shift(1, 0, 16, 0.1, 0.1), shift(2, 16, 24, 0.2, 0.2)]), { operations: 2, sales: 0.3, returns: 0, cash_expected: 0.3, profit: 0.3 })
  assert.equal(dayTotals([shift(1, 0, 16, 1, null), shift(2, 16, 24, 1, null)]).profit, null)
})

const at = (time: string) => Date.parse(`2026-01-05T${time}:00Z`)
const waiting = (snoozed: string | null) => ({
  pending: {
    day: '2026-01-05',
    shift_no: 1,
    planned_end: '2026-01-05T16:00:00+00:00',
    expires_at: '2026-01-05T17:00:00+00:00',
    snoozed_until: snoozed && `2026-01-05T${snoozed}:00+00:00`,
  },
  next: null,
})

test('the question, its postponement, and the end of the delay', () => {
  assert.deepEqual(promptAt(waiting(null), at('16:12'))?.late, 12)
  assert.equal(promptAt(waiting(null), at('16:12'))?.wait, 0)
  assert.equal(promptAt(waiting('16:25'), at('16:12'))?.wait, 13)
  assert.equal(promptAt(waiting('16:25'), at('16:25'))?.wait, 0)
  assert.equal(promptAt(waiting(null), at('17:00')), null)
  assert.equal(promptAt({ pending: null, next: null }, at('16:12')), null)
})

test('the next reading: the planned end, the end of a postponement, or a regular one', () => {
  assert.equal(refreshIn({ pending: null, next: { planned_end: '2026-01-05T16:00:00+00:00' } }, at('15:59')), 60_000)
  assert.equal(refreshIn({ pending: null, next: null }, at('10:00')), 300_000)
  assert.equal(refreshIn(waiting(null), at('16:10')), 30_000)
  assert.equal(refreshIn(waiting('16:25'), Date.parse('2026-01-05T16:24:50Z')), 10_000)
})
