import assert from 'node:assert/strict'
import { test } from 'node:test'
import { fold, matchesQuery, searchText } from './search.ts'

test('the prepared text answers like matchesQuery', () => {
  const rows = [['Paracétamol ', 'paracétamol', 'Comprimé', '3400930000001'], ['EFFERALGAN', null, undefined, null], ['شراب', '', 'sirop', null]]
  const queries = ['', ' ', 'para', 'CETA', 'primé', 'mol comp', '34009', 'gan', 'شرا', 'sirop', 'zzz', 'mol ']
  for (const fields of rows)
    for (const q of queries) assert.equal(fold(q) === '' || searchText(fields).includes(fold(q)), matchesQuery(q, fields), `${q} in ${fields[0]}`)
})
