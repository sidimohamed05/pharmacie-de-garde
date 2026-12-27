// node --test web/src/face/loading.test.ts — face loading bar and background download.
import assert from 'node:assert/strict'
import { test } from 'node:test'
import { MODEL_BYTES, loadProgress, mayPreload } from './loading.ts'

test('the bar only moves forward through the stages and files', () => {
  const none = new Set<string>()
  const one = new Set(['faceres.bin'])
  const all = new Set(Object.keys(MODEL_BYTES))
  const steps = [
    loadProgress('library', none),
    loadProgress('models', none),
    loadProgress('models', one),
    loadProgress('models', all),
    loadProgress('warmup', all),
    loadProgress('ready', all),
  ]
  assert.deepEqual([...steps].sort((a, b) => a - b), steps)
  assert.equal(steps.at(-1), 1)
})

test('models saved in the browser: no file is requested, warmup still shows', () => {
  assert.equal(loadProgress('warmup', new Set()), 0.85)
})

test('an unknown file does not move the bar', () => {
  assert.equal(loadProgress('models', new Set(['other.bin'])), loadProgress('models', new Set()))
})

test('background download: not offline, not on data saver, not on 2g', () => {
  assert.equal(mayPreload(true, undefined), true) // browsers without the connection API
  assert.equal(mayPreload(true, { effectiveType: '4g', saveData: false }), true)
  assert.equal(mayPreload(false, undefined), false)
  assert.equal(mayPreload(true, { saveData: true }), false)
  assert.equal(mayPreload(true, { effectiveType: '2g' }), false)
  assert.equal(mayPreload(true, { effectiveType: 'slow-2g' }), false)
})
