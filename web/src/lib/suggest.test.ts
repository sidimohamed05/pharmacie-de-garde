import assert from 'node:assert/strict'
import { test } from 'node:test'
import { buildSuggestIndex, suggest, suggestExact } from './suggest.ts'

const items = [
  { id: '1', name: 'DOLIPRANE 1000 MG', dci: 'paracétamol' },
  { id: '2', name: 'DOLIPRANE 500 MG', dci: 'paracétamol' },
  { id: '3', name: 'DOLIRHUME', dci: 'paracétamol' },
  { id: '4', name: 'AMOXICILLINE 500 MG', dci: 'amoxicilline' },
  { id: '5', name: 'AUGMENTIN 1 G', dci: 'amoxicilline' },
]
const context = { stockIds: new Set(['2', '4']), soldRank: new Map([['5', 1]]) }
const ids = (list: { item: { id: string } }[]) => list.map((s) => s.item.id)
const queries = ['do', 'dol', 'doliprane', 'dolirpane', 'dolirpane 500', 'amox', 'augmantin', 'paracetamol', '500 mg', 'qzxw']

test('the exact matches come first, the typing mistakes are only added under them', () => {
  const index = buildSuggestIndex(items)
  for (const q of queries) {
    const exact = suggestExact(index, q, context)
    const whole = suggest(index, q, context)
    assert.deepEqual(ids(whole).slice(0, exact.results.length), ids(exact.results), q)
    assert.deepEqual(ids(exact.complete ? exact.complete() : exact.results), ids(whole), q)
  }
})

test('what is kept from one letter to the next changes no answer', () => {
  const used = buildSuggestIndex(items)
  for (let pass = 0; pass < 3; pass++)
    for (const q of queries) assert.deepEqual(ids(suggest(used, q, context)), ids(suggest(buildSuggestIndex(items), q, context)), q)
})

test('a typing mistake is found', () => {
  assert.deepEqual(ids(suggest(buildSuggestIndex(items), 'dolirpane', context)).slice(0, 2), ['2', '1'])
  assert.deepEqual(suggestExact(buildSuggestIndex(items), 'dolirpane', context).results, [])
})
