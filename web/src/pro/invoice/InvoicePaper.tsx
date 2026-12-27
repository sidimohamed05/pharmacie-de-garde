import type { SaleInvoice } from '../../data'
import { formatPhone } from '../../lib/format'

/*
 * The paper itself (A4, like the pharmacy's receipt). Always in French and left-to-right, whatever the language of
 * the app: it is a document handed to the customer, not a screen.
 */
const amount = new Intl.NumberFormat('fr-FR', { minimumFractionDigits: 2, maximumFractionDigits: 2 })
const when = new Intl.DateTimeFormat('fr-FR', {
  day: '2-digit',
  month: '2-digit',
  year: 'numeric',
  hour: '2-digit',
  minute: '2-digit',
  timeZone: 'Africa/Nouakchott',
})

const head = 'border border-black px-1 py-1 font-bold'
const cell = 'border border-black px-1 py-1 align-top'
// A very large amount goes on two lines rather than over its neighbour.
const figure = `${cell} text-end tabular-nums wrap-anywhere`

export function InvoicePaper({ invoice }: { invoice: SaleInvoice }) {
  const { header } = invoice
  return (
    <article dir="ltr" lang="fr" className="min-w-[34rem] bg-white text-start text-[13px] leading-snug text-black print:min-w-0 print:text-[12px]">
      <header className="flex items-start justify-between gap-4 border-b-2 border-black pb-3">
        <div className="flex min-w-0 items-start gap-3">
          {invoice.logo && <img src={invoice.logo} alt="" className="max-h-16 max-w-24 shrink-0 object-contain" />}
          <div className="min-w-0">
            <p className="text-lg font-extrabold wrap-anywhere" dir="auto">
              {header.name}
            </p>
            {header.nif && <p>NIF : {header.nif}</p>}
          </div>
        </div>
        <p className="shrink-0 text-lg font-extrabold">FACTURE</p>
      </header>

      <dl className="my-3 grid grid-cols-[auto_minmax(0,1fr)] gap-x-3 gap-y-0.5">
        <dt className="font-bold">Client :</dt>
        <dd className="wrap-anywhere">
          <bdi>{invoice.customer ?? 'Client cash'}</bdi>
        </dd>
        <dt className="font-bold">Référence :</dt>
        <dd className="font-bold">{invoice.number}</dd>
        <dt className="font-bold">Date :</dt>
        <dd>{when.format(new Date(invoice.sold_at))}</dd>
      </dl>

      {invoice.returned && (
        <p className="mb-3 border-2 border-black p-2 text-center font-extrabold">
          {invoice.returned === 'full' ? 'VENTE ANNULÉE APRÈS L’ÉMISSION' : 'ARTICLES RETOURNÉS APRÈS L’ÉMISSION'}
        </p>
      )}

      {/* Fixed shares of the page: no content can widen the table. */}
      <table className="w-full table-fixed border-collapse">
        <colgroup>
          <col className="w-[18%]" />
          <col className="w-[41%]" />
          <col className="w-[8%]" />
          <col className="w-[15%]" />
          <col className="w-[18%]" />
        </colgroup>
        <thead>
          <tr>
            <th className={`${head} text-start`}>Code/REF</th>
            <th className={`${head} text-start`}>Désignation</th>
            <th className={`${head} text-end`}>Qté</th>
            <th className={`${head} text-end`}>PU</th>
            <th className={`${head} text-end`}>S.Total</th>
          </tr>
        </thead>
        <tbody>
          {invoice.lines.map((line, i) => (
            <tr key={i} className="break-inside-avoid">
              <td className={`${cell} tabular-nums wrap-anywhere`}>{line.code}</td>
              <td className={`${cell} wrap-anywhere`}>{line.name}</td>
              <td className={figure}>{line.quantity}</td>
              <td className={figure}>{amount.format(line.unit_price)}</td>
              <td className={figure}>{amount.format(line.subtotal)}</td>
            </tr>
          ))}
        </tbody>
      </table>

      <dl className="ms-auto mt-3 grid w-fit break-inside-avoid grid-cols-[auto_auto] gap-x-6 gap-y-0.5 text-end">
        <dt className="text-start font-bold">Total</dt>
        <dd className="tabular-nums">{amount.format(invoice.subtotal)}</dd>
        {invoice.discount !== 0 && (
          <>
            <dt className="text-start font-bold">Remise</dt>
            <dd className="tabular-nums">{amount.format(-invoice.discount)}</dd>
          </>
        )}
        <dt className="border-t-2 border-black pt-1 text-start text-base font-extrabold">Net à payer (MRU)</dt>
        <dd className="border-t-2 border-black pt-1 text-base font-extrabold tabular-nums">{amount.format(invoice.total)}</dd>
      </dl>

      {(header.phones.length > 0 || header.bank_account || header.bank_name) && (
        <footer className="mt-6 break-inside-avoid border-t border-black pt-2 text-center wrap-anywhere">
          {header.phones.length > 0 && <p>Tél : {header.phones.map(formatPhone).join('  ·  ')}</p>}
          {(header.bank_name || header.bank_account) && (
            <p>Compte bancaire : {[header.bank_name, header.bank_account].filter(Boolean).join(' — ')}</p>
          )}
        </footer>
      )}
    </article>
  )
}

/*
 * What the printer gets (see index.css). The @page rule is unnamed, so it does not depend on a browser's support for
 * named pages, and it exists only while an invoice is open.
 */
export function InvoicePrint({ invoice }: { invoice: SaleInvoice }) {
  return (
    <div className="invoice-print">
      <style>{'@page { size: A4; margin: 12mm 15mm; }'}</style>
      <InvoicePaper invoice={invoice} />
    </div>
  )
}
