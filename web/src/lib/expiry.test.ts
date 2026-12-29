import assert from 'node:assert/strict'
import { test } from 'node:test'
import { maskExpiry, typedExpiry } from './expiry.ts'

/** Types (or, for « < », backspaces) at the end of the field. */
const keys = (sequence: string, start = '') =>
  [...sequence].reduce((text, key) => maskExpiry(key === '<' ? text.slice(0, -1) : text + key, text).text, start)

test('the slash is put in after the month', () => {
  assert.equal(keys('1'), '1')
  assert.equal(keys('12'), '12/')
  assert.equal(keys('122027'), '12/2027')
  assert.equal(keys('12/2027'), '12/2027')
  assert.equal(keys('6/2027'), '06/2027')
  assert.equal(keys('١٢٢٠٢٧'), '12/2027')
  assert.equal(keys('12202799'), '12/2027')
  assert.equal(maskExpiry('6/2027', '').text, '06/2027')
})

test('backspace goes through the slash', () => {
  assert.equal(keys('<', '12/2027'), '12/202')
  assert.equal(keys('<<<<', '12/2027'), '12')
  assert.equal(keys('<<<<<', '12/2027'), '1')
  assert.equal(keys('<', '12/'), '1')
  assert.equal(keys('2', keys('<', '12/')), '12/')
})

test('the cursor stays where the user edits', () => {
  // Backspace just after the slash takes the digit before it.
  assert.deepEqual(maskExpiry('122027', '12/2027', 2), { text: '12/027', caret: 1 })
  // Typing the second digit of a month in front of the year.
  assert.deepEqual(maskExpiry('062/027', '02/027', 2), { text: '06/2027', caret: 3 })
})

test('a typed date is the last day of its month, or says what is wrong', () => {
  const today = '2026-12-29'
  assert.deepEqual(typedExpiry('02/2028', today), { day: '2028-02-29', problem: null })
  assert.equal(typedExpiry('12/202', today).problem, 'incomplete')
  assert.equal(typedExpiry('1', today).problem, 'incomplete')
  assert.equal(typedExpiry('13/', today).problem, 'month')
  assert.equal(typedExpiry('00/2027', today).problem, 'month')
  assert.equal(typedExpiry('12/2025', today).problem, 'year')
  assert.equal(typedExpiry('12/2101', today).problem, 'year')
})
