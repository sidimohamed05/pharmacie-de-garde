import assert from 'node:assert/strict'
import { test } from 'node:test'
import { gtiAmount, gtiDate, parseGtiFile } from './gtiParse.ts'

test('amounts and dates', () => {
  assert.equal(gtiAmount('1 234,50'), '1234.50')
  assert.equal(gtiAmount('1,234.5'), '1234.5')
  assert.equal(gtiAmount('99999.99'), '99999.99')
  assert.equal(gtiDate('5/3/2026'), '2026-03-05')
  assert.equal(gtiDate('2026-03-05'), '2026-03-05')
})

test('the payments report: headings under a title, an empty column, blank lines', () => {
  const file = parseGtiFile([
    {
      title: 'Sheet1',
      rows: [
        ['Pharmacie Exemple'],
        [''],
        ['Code', 'Montant dû', '', "Date d'exigibilité", 'Débiteur', 'Utilisateur'],
        ['00001/26', '1500', '', '01/02/2026', 'Grossiste Exemple', 'user'],
        ['', '', '', '', '', ''],
        ['00002/26', '20,5', '', '10/02/2026', 'Client Exemple', 'user'],
      ],
    },
  ])
  assert.equal(file?.kind, 'dues')
  assert.deepEqual(file?.rows, [
    { code: '00001/26', party: 'Grossiste Exemple', amount: '1500', due: '2026-02-01', user: 'user' },
    { code: '00002/26', party: 'Client Exemple', amount: '20.5', due: '2026-02-10', user: 'user' },
  ])
})

test('another file is not recognised', () => {
  assert.equal(parseGtiFile([{ title: 's', rows: [['Nom', 'Stock'], ['a', '1']] }]), null)
})
