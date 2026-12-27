// node --test web/src/face/position.test.ts — the early answer to a GPS fix at clock-in.
import assert from 'node:assert/strict'
import { test } from 'node:test'
import { positionVerdict, type PlaceRule } from './position.ts'

const rule: PlaceRule = { demo: false, lat: 18.1, lng: -15.98, radius: 100 }
const at = (lat: number) => ({ ok: true as const, pos: { lat, lng: -15.98 } })

test('inside the radius: the position is sent', () => {
  assert.deepEqual(positionVerdict(at(18.1005), rule), { ok: true, pos: { lat: 18.1005, lng: -15.98 } })
})

test('outside: the distance and the radius', () => {
  const v = positionVerdict(at(18.103), rule)
  assert.ok(!v.ok && v.result.result === 'too_far')
  assert.ok(v.result.distance_m > 300 && v.result.distance_m < 360)
  assert.equal(v.result.radius_m, 100)
})

test('no position: required, except in demo mode', () => {
  assert.deepEqual(positionVerdict({ ok: false }, rule), { ok: false, result: { result: 'location_required' } })
  assert.deepEqual(positionVerdict({ ok: false }, { ...rule, demo: true }), { ok: true, pos: null })
})

test('demo mode and a pharmacy without coordinates ignore the distance', () => {
  assert.equal(positionVerdict(at(19), { ...rule, demo: true }).ok, true)
  assert.equal(positionVerdict(at(19), { ...rule, lat: null }).ok, true)
})
