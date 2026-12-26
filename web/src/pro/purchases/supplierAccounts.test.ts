import assert from 'node:assert/strict'
import { test } from 'node:test'
import { parseSupplierAccounts, readTerms } from './supplierAccounts.ts'

test('columns by name; an unclear condition changes nothing', () => {
  const rows = parseSupplierAccounts({
    title: '',
    rows: [
      ['fournisseur', 'code_client_pharmacie', 'conditions_observees'],
      ['GROSSISTE A', 'C-012', 'Crédit 30 jours'],
      ['GROSSISTE B', '', 'comptant'],
      ['', 'x', ''],
    ],
  })!
  assert.deepEqual(rows, [
    { name: 'GROSSISTE A', customer_no: 'C-012', terms: 'credit', credit_days: 30 },
    { name: 'GROSSISTE B', customer_no: '', terms: 'cash', credit_days: null },
  ])
  assert.deepEqual(readTerms('comptant ou crédit 15j'), { terms: '', credit_days: null })
  assert.deepEqual(readTerms('à 45 jours'), { terms: 'credit', credit_days: 45 })
  assert.equal(parseSupplierAccounts({ title: '', rows: [['a', 'b']] }), null)
})
