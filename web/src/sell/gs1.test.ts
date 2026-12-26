// node --test web/src/sell/gs1.test.ts — GS1 DataMatrix on medicine boxes.
import assert from 'node:assert/strict'
import { test } from 'node:test'
import { gs1Date, parseScan } from './gs1.ts'
import { normalizeBarcode } from './scan.ts'

const GS = String.fromCharCode(29)
const GTIN = '03400936963504' // CIP13 3400936963504 as a GTIN-14
const CIP13 = '3400936963504'

test('01 + 17 + 10, then the serial after a separator (21 ignored)', () => {
  assert.deepEqual(parseScan(`01${GTIN}17270630` + `10AB12${GS}21SERIAL987`), {
    code: CIP13,
    expiry: '2027-06-30',
    lot: 'AB12',
    gs1: true,
  })
})

test('serial first: each variable field ends at its separator', () => {
  const s = parseScan(`01${GTIN}21XYZ17270101${GS}1727113010LOT-9`)
  assert.equal(s.code, CIP13)
  assert.equal(s.expiry, '2027-11-30')
  assert.equal(s.lot, 'LOT-9')
})

test('symbology prefix ]d2 and leading FNC1 (as ZXing gives it)', () => {
  for (const raw of [`]d201${GTIN}1727063010A1`, `${GS}01${GTIN}1727063010A1`, `]d2${GS}01${GTIN}1727063010A1`]) {
    const s = parseScan(raw)
    assert.deepEqual([s.code, s.expiry, s.lot, s.gs1], [CIP13, '2027-06-30', 'A1', true], JSON.stringify(raw))
  }
})

test('human readable form with brackets', () => {
  const s = parseScan(`(01)${GTIN}(17)270630(10)AB12(21)99`)
  assert.deepEqual([s.code, s.expiry, s.lot], [CIP13, '2027-06-30', 'AB12'])
})

test('day 00 = last day of the month; impossible dates are dropped', () => {
  assert.equal(gs1Date('280200'), '2028-02-29')
  assert.equal(gs1Date('270400'), '2027-04-30')
  assert.equal(gs1Date('271301'), null)
  assert.equal(gs1Date('270231'), null)
})

test('a plain EAN-13 is only a code', () => {
  assert.deepEqual(parseScan(CIP13), { code: CIP13, expiry: null, lot: null, gs1: false })
})

test('the sale uses the GTIN only', () => {
  assert.equal(normalizeBarcode(`]d2${GS}01${GTIN}17270630` + `10AB12${GS}21S`), CIP13)
  assert.equal(normalizeBarcode('360052335143'), '0360052335143') // UPC-A
})

test('a GTIN-14 that does not start with 0 is kept whole', () => {
  assert.equal(parseScan('0113400936963501').code, '13400936963501')
})
