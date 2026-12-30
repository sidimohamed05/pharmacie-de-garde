import assert from 'node:assert/strict'
import { test } from 'node:test'
import { maskCode, normalizeCode } from './reservationCode.ts'

/** Types one character after the other at the end of the field. */
const type = (keys: string) => [...keys].reduce((value, key) => maskCode(value + key, value.length + 1, value, 'insertText').value, '')
const erase = (value: string, caret = value.length) =>
  maskCode(value.slice(0, caret - 1) + value.slice(caret), caret - 1, value, 'deleteContentBackward')

test('the dash comes after DW, in capitals, never twice', () => {
  assert.equal(type('d'), 'D')
  assert.equal(type('dw'), 'DW-')
  assert.equal(type('dwhw29'), 'DW-HW29')
  assert.equal(type('dw-hw29'), 'DW-HW29')
  assert.equal(type('dw--hw29'), 'DW-HW29')
})

test('a pasted code is kept as it is', () => {
  for (const pasted of ['DW-HW29', 'dw-hw29', 'DWHW29', ' DW HW29 ']) {
    assert.deepEqual(maskCode(pasted, pasted.length, '', 'insertFromPaste'), { value: 'DW-HW29', caret: 7 })
  }
})

test('Backspace never gets stuck on the dash', () => {
  let value = 'DW-HW29'
  const seen: string[] = []
  while (value) seen.push((value = erase(value).value))
  assert.deepEqual(seen, ['DW-HW2', 'DW-HW', 'DW-H', 'DW-', 'D', ''])
  assert.deepEqual(erase('DW-HW29', 3), { value: 'DW-HW29', caret: 2 })
})

test('a code typed without DW still matches', () => {
  assert.equal(type('hw29'), 'HW29')
  assert.equal(normalizeCode(type('hw29')), 'DW-HW29')
})
