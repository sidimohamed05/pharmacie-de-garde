import assert from 'node:assert/strict'
import { test } from 'node:test'
import { parseGtiAccounts } from './gtiAccountsParse.ts'

// Invented names, phones and amounts: the layout of GTI's report, never its content.
const line = (label: string, phone: string, debit: string, credit: string) => ['', label, '', '', phone, '', '0', '0', debit, '', credit]
const sheet = (count: number, lines: string[][]) => [
  {
    title: 's',
    rows: [
      ['', 'Liste de comptes'],
      ['', 'Date de tirage :', '', '05/03/2026 10:00:00'],
      ['', '', '', '', '', `Nombre de comptes : ${count}`],
      ['', 'Intitulé du compte', '', '', 'Telephone', '', 'Total débit', 'Total crédit', 'Solde débiteur', '', 'Solde créditeur'],
      ...lines,
      ['', '', '', '', '', '', '', '', '', 'Pag-0001'],
    ],
  },
]

test('classes by prefix, balances and phones', () => {
  const file = parseGtiAccounts(
    sheet(14, [
      line('401001 - Grossiste  Test', '22 11 11 11', '0', '1500.5'),
      line('401002 - Fournisseur Zero', '-', '0', '0'),
      line('401003 - Fournisseur Inverse', '-', '20', '0'),
      line('410010 - Client Test', 'NOM REPETE', '300', '0'),
      line('420001 - Client Deux', '+22233111111', '40,25', '0'),
      line('4201 - Client Trois', '12345678', '10', '0'),
      line('415001 - Client Avoir', '-', '0', '5'),
      line('410001 - WALLET', '-', '900', '0'),
      line('650001 - Charge', '-', '70', '0'),
      line('5601 - Caisse', '-', '0', '80'),
      line('4020000 - Autre', '-', '0', '90'),
      line('42 - Parent', '-', '0', '0'),
      line('410007 - Client Quatre', '-', '60', '0'),
      line('512 - Inconnu', '-', '5', '0'),
    ]),
  )
  assert.ok(file)
  assert.equal(file.date, '2026-03-05')
  assert.deepEqual(
    file.accounts.map((a) => [a.kind, a.code, a.name, a.phone, a.balance]),
    [
      ['supplier', '401001', 'Grossiste Test', '+22222111111', 1500.5],
      ['customer', '410010', 'Client Test', '', 300],
      ['customer', '420001', 'Client Deux', '+22233111111', 40.25],
      ['customer', '4201', 'Client Trois', '', 10],
      ['supplier', '4020000', 'Autre', '', 90],
      ['customer', '410007', 'Client Quatre', '', 60],
    ],
  )
  assert.deepEqual(file.counts, {
    lines: 14, suppliers: 2, customers: 4, excluded: 3, zero: 2,
    oppositeSupplier: 1, oppositeCustomer: 1, unlisted: 1,
  })
})

test('another report, or a file read in part, is refused', () => {
  assert.equal(parseGtiAccounts([{ title: 's', rows: [['Code', 'Montant'], ['1', '2']] }]), null)
  assert.equal(parseGtiAccounts(sheet(2, [line('401001 - A B', '-', '0', '1')])), null)
})
