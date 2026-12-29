import assert from 'node:assert/strict'
import test from 'node:test'
import type { StatementRow } from '../../data'
import type { Messages } from '../../i18n/ar'
import { statementLabel } from './statementLabel.ts'

const tp = { moves: { payment: 'Paiement' } } as Messages['purchases']
const noCash = { settle: 'Règlement sans caisse', settleReasons: { credit_note: 'Avoir' } } as Messages['noCash']
const row = (extra: Partial<StatementRow>) => ({ kind: 'payment', method: null, ...extra }) as StatementRow

test('a settlement is never labelled with a payment method', () => {
  assert.equal(statementLabel(row({ settle_reason: 'credit_note' }), tp, noCash, () => 'Espèces'), 'Règlement sans caisse · Avoir')
})

test('a payment keeps its method', () => {
  assert.equal(statementLabel(row({ method: 'cash' }), tp, noCash, () => 'Espèces'), 'Paiement · Espèces')
})
