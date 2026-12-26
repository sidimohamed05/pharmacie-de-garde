// node --test web/src/lib/saleLocation.test.ts — « sales inside the pharmacy only ».
import assert from 'node:assert/strict'
import { test } from 'node:test'
import { needsPosition, positionOf, saleProblem, type SaleFix, type SaleLocationRule } from './saleLocation.ts'

const rule: SaleLocationRule = { enabled: true, radius_m: 100, lat: 18.1, lng: -15.98, device: null }
const at = (lat: number, accuracy = 10, mock = false): SaleFix => ({ ok: true, lat, lng: -15.98, accuracy, at: 1000, mock })

test('off, or an approved device: no position needed', () => {
  assert.equal(needsPosition({ ...rule, enabled: false }), false)
  assert.equal(needsPosition({ ...rule, device: 'Caisse' }), false)
  assert.equal(saleProblem({ ...rule, device: 'Caisse' }, { ok: false, reason: 'denied' }), null)
  assert.equal(needsPosition(null), false)
})

test('inside the circle', () => {
  assert.equal(saleProblem(rule, at(18.1005)), null) // about 56 m
})

test('outside: the distance in metres', () => {
  const p = saleProblem(rule, at(18.105))
  assert.ok(p?.kind === 'outside' && p.distance > 500 && p.distance < 620)
})

test('accuracy worse than the radius, mock, no permission, location off', () => {
  assert.equal(saleProblem(rule, at(18.1, 150))?.kind, 'inaccurate')
  assert.equal(saleProblem(rule, at(18.1, 10, true))?.kind, 'mock')
  assert.equal(saleProblem(rule, { ok: false, reason: 'denied' })?.kind, 'denied')
  assert.equal(saleProblem(rule, { ok: false, reason: 'off' })?.kind, 'off')
  assert.equal(saleProblem(rule, { ok: false, reason: 'timeout' })?.kind, 'unavailable')
})

test('the age of the fix is sent, not the phone clock', () => {
  assert.equal(positionOf(at(18.1), 13_400)?.age_s, 12)
  assert.equal(positionOf({ ok: false, reason: 'off' }, 0), null)
})
