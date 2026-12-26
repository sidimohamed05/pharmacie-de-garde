import { FileSpreadsheet, Printer, TriangleAlert } from 'lucide-react'
import { useState, type ReactNode } from 'react'
import { Link } from 'react-router'
import { Alert, Button } from '../../components/Form'
import { DateText, Money } from '../../components/Numbers'
import { BottomSheet } from '../../components/ui/BottomSheet'
import { useI18n } from '../../i18n/context'
import { isNativeApp } from '../../lib/native'
import { buildWorkbook, type Cell } from '../../lib/xlsx'
import { proErrorMessage } from '../errors'
import { downloadBlob } from '../import/template'
import { OpeningForm } from './OpeningForm'

export type AccountRow = {
  label: string
  day: string
  ref: string | null
  invoiceId: string | null
  reference: string | null
  /** A sale: its medicines. */
  details: string | null
  debit: number
  credit: number
  balance: number
  counted: boolean
  beforeOpening: boolean
  /** Extra line under the movement. */
  extra?: ReactNode
}

export type Account = {
  name: string
  openingBalance: number
  openingDate: string | null
  hasOpening: boolean
  gtiLines: number
  totalDebit: number
  totalCredit: number
  balance: number
  rows: AccountRow[]
}

/** The account of a supplier or a customer: opening balance, movements, running balance; Excel and print. */
export function StatementView({
  account,
  header,
  pharmacyName,
  columns,
  openingHint,
  onSetOpening,
  actions,
}: {
  account: Account
  /** The party's card. */
  header: ReactNode
  pharmacyName: string
  columns: { debit: string; credit: string }
  openingHint: string
  /** null: the reader may not change it. */
  onSetOpening: ((amount: number, date: string) => Promise<void>) | null
  actions?: ReactNode
}) {
  const { t, dir } = useI18n()
  const tp = t.purchases
  const [editing, setEditing] = useState(false)
  const [exportError, setExportError] = useState<string | null>(null)
  const cell = 'px-3 py-2 text-end align-top whitespace-nowrap'
  // On a phone the two amount columns would push the balance off the screen: the amount goes under the movement.
  const side = `${cell} hidden sm:table-cell print:table-cell`
  const amount = (value: number) => (value ? <Money value={value} /> : '—')

  const exportExcel = async () => {
    const money = (label: string) => `${label} (${t.units.currency})`
    const opening: Cell[] = [account.openingDate, tp.opening, null, null, null, account.openingBalance]
    const blob = await buildWorkbook([
      {
        name: tp.statement,
        rightToLeft: dir === 'rtl',
        headers: [tp.colDate, tp.colMove, tp.colRef, money(columns.debit), money(columns.credit), money(tp.colBalance)],
        textColumns: [2],
        rows: [
          opening,
          ...account.rows.map((r): Cell[] => [
            r.day,
            r.counted ? r.label : `${r.label} (${t.parties.forRecord})`,
            [r.ref, r.reference, r.details].filter(Boolean).join(' · ') || null,
            r.debit || null,
            r.credit || null,
            r.balance,
          ]),
          [null, tp.total, null, account.totalDebit, account.totalCredit, account.balance],
        ],
      },
    ])
    downloadBlob(blob, `dawai-${account.name.replace(/[^\p{L}\p{N}]+/gu, '-')}.xlsx`)
  }

  return (
    <div className="mb-4 flex flex-col gap-4">
      <section className="flex flex-col gap-1 rounded-card border border-edge bg-white p-4">
        {/* The paper says whose account it is. */}
        <p className="hidden text-sm text-slate print:block">
          <bdi>{pharmacyName}</bdi>
        </p>
        {header}
      </section>

      <p className="flex flex-wrap justify-between gap-2 rounded-card bg-navy p-4 font-display text-xl font-extrabold text-white print:border print:border-navy print:bg-white print:text-navy">
        <span>{tp.balanceDue}</span>
        <span className="text-lime print:text-navy">
          <Money value={account.balance} />
        </span>
      </p>

      {!account.hasOpening && account.gtiLines > 0 && (
        <p role="alert" className="flex items-start gap-2 rounded-card bg-warn-soft p-3 font-semibold print:hidden">
          <TriangleAlert size={20} aria-hidden="true" className="mt-0.5 shrink-0 text-warn-ink" />
          {t.parties.needsOpening}
        </p>
      )}

      <div className="flex flex-wrap gap-2 print:hidden">
        {actions}
        {onSetOpening && (
          <Button type="button" variant={account.hasOpening ? 'secondary' : 'primary'} onClick={() => setEditing(true)}>
            {t.parties.setOpening}
          </Button>
        )}
        <Button type="button" variant="secondary" onClick={() => void exportExcel().catch((e) => setExportError(proErrorMessage(e, t)))}>
          <FileSpreadsheet size={18} aria-hidden="true" />
          {tp.exportExcel}
        </Button>
        {/* The Android app has no print window. */}
        {!isNativeApp && (
          <Button type="button" variant="secondary" onClick={() => window.print()}>
            <Printer size={18} aria-hidden="true" />
            {tp.print}
          </Button>
        )}
      </div>

      {exportError && <Alert kind="error">{exportError}</Alert>}

      <div className="overflow-x-auto rounded-card border border-edge bg-white print:overflow-visible print:border-0">
        <table className="w-full text-sm">
          <thead>
            <tr className="border-b border-edge bg-mist">
              <th className="px-3 py-2 text-start">{tp.colMove}</th>
              <th className={side}>{columns.debit}</th>
              <th className={side}>{columns.credit}</th>
              <th className={cell}>{tp.colBalance}</th>
            </tr>
          </thead>
          <tbody>
            <tr className="border-b border-edge">
              <td className="px-3 py-2">
                <span className="block font-bold">{tp.opening}</span>
                {account.openingDate && <DateText day={account.openingDate} />}
              </td>
              <td className={side}>—</td>
              <td className={side}>—</td>
              <td className={`${cell} font-bold`}>
                <Money value={account.openingBalance} />
              </td>
            </tr>
            {account.rows.map((r, i) => (
              <tr key={i} className={`border-b border-edge break-inside-avoid ${r.counted ? '' : 'bg-mist/60 text-slate'}`}>
                <td className="px-3 py-2">
                  <span className="block font-bold">{r.label}</span>
                  <DateText day={r.day} />
                  {r.ref && (
                    <>
                      {' · '}
                      {r.invoiceId ? (
                        <Link to={`/pro/purchases/${r.invoiceId}`} className="text-teal-dark underline">
                          <bdi dir="ltr">{r.ref}</bdi>
                        </Link>
                      ) : (
                        <bdi dir="ltr">{r.ref}</bdi>
                      )}
                    </>
                  )}
                  {r.reference && (
                    <>
                      {' · '}
                      <bdi dir="ltr">{r.reference}</bdi>
                    </>
                  )}
                  {r.details && <span className="block break-words whitespace-normal text-slate">{r.details}</span>}
                  <span className="block font-semibold sm:hidden print:hidden">
                    {r.debit ? columns.debit : columns.credit}: <Money value={r.debit || r.credit} />
                  </span>
                  {r.extra}
                  {!r.counted && <span className="block text-xs font-semibold">{t.parties.forRecord}</span>}
                  {r.beforeOpening && (
                    <span className="mt-1 flex items-start gap-1 font-semibold text-warn-ink">
                      <TriangleAlert size={14} aria-hidden="true" className="mt-0.5 shrink-0" />
                      {tp.beforeOpening}
                    </span>
                  )}
                </td>
                <td className={side}>{amount(r.debit)}</td>
                <td className={side}>{amount(r.credit)}</td>
                <td className={`${cell} font-bold`}>
                  <Money value={r.balance} />
                </td>
              </tr>
            ))}
            <tr className="bg-mist font-bold">
              <td className="px-3 py-2">{tp.total}</td>
              <td className={side}>
                <Money value={account.totalDebit} />
              </td>
              <td className={side}>
                <Money value={account.totalCredit} />
              </td>
              <td className={cell}>
                <Money value={account.balance} />
              </td>
            </tr>
          </tbody>
        </table>
      </div>

      {onSetOpening && (
        <BottomSheet open={editing} onClose={() => setEditing(false)} title={tp.opening}>
          {editing && (
            <OpeningForm
              hint={openingHint}
              amount={account.hasOpening || account.openingBalance ? account.openingBalance : null}
              date={account.openingDate}
              onSave={async (value, day) => {
                await onSetOpening(value, day)
                setEditing(false)
              }}
            />
          )}
        </BottomSheet>
      )}
    </div>
  )
}
