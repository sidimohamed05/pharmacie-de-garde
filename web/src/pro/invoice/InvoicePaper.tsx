import type { SaleInvoice } from '../../data'
import { formatPhone } from '../../lib/format'
import { invoiceLogo, PRINT_AREA, type PaperWidth } from './paperWidth'

/*
 * The paper itself, a receipt: one column that fits an 80 mm or 58 mm thermal roll, or A4. Black only (thermal printers
 * have no grey). Always in French and left-to-right, whatever the language of the app: it is a document handed to the
 * customer, not a screen.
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

const rule = 'border-t border-dashed border-black'
const TEXT: Record<PaperWidth, string> = { '80': 'text-[12px]', '58': 'text-[10.5px]', a4: 'text-[13px]' }

function Row({ label, value, className = '' }: { label: string; value: string; className?: string }) {
  return (
    <p className={`flex flex-wrap items-baseline justify-between gap-x-2 ${className}`}>
      <span>{label}</span>
      <span className="ms-auto tabular-nums">{value}</span>
    </p>
  )
}

export function InvoicePaper({ invoice, width }: { invoice: SaleInvoice; width: PaperWidth }) {
  const { header } = invoice
  return (
    <article
      dir="ltr"
      lang="fr"
      // The width is the printable length of the paper itself, never the screen's: nothing can be cut off.
      style={{ width: PRINT_AREA[width] }}
      className={`mx-auto box-border max-w-full bg-white text-start leading-snug wrap-anywhere text-black ${TEXT[width]}`}
    >
      <header className="flex flex-col items-center gap-0.5 pb-2 text-center">
        <img src={invoiceLogo(invoice)} alt="" className="mb-1 max-h-16 max-w-[60%] object-contain" />
        <p className="text-[1.35em] leading-tight font-extrabold" dir="auto">
          {header.name}
        </p>
        {header.address && <p dir="auto">{header.address}</p>}
        {header.phones.length > 0 && (
          // A number is never cut in two: a line breaks between numbers only.
          <p className="flex flex-wrap justify-center gap-x-2">
            <span>Tél :</span>
            {header.phones.map((phone) => (
              <span key={phone} className="whitespace-nowrap">
                {formatPhone(phone)}
              </span>
            ))}
          </p>
        )}
        {header.nif && <p>NIF : {header.nif}</p>}
      </header>

      <section className={`${rule} py-2`}>
        <p className="text-center text-[1.15em] font-extrabold tracking-wide">FACTURE {invoice.number}</p>
        <Row label="Date" value={when.format(new Date(invoice.sold_at))} />
        <p>
          Client : <bdi>{invoice.customer ?? 'Client cash'}</bdi>
        </p>
      </section>

      {invoice.returned && (
        <p className="mb-2 border-2 border-black p-1.5 text-center font-extrabold">
          {invoice.returned === 'full' ? 'VENTE ANNULÉE APRÈS L’ÉMISSION' : 'ARTICLES RETOURNÉS APRÈS L’ÉMISSION'}
        </p>
      )}

      <ul className={`${rule} py-1`}>
        {invoice.lines.map((line, i) => (
          <li key={i} className="break-inside-avoid py-1">
            <p className="font-bold" dir="auto">
              {line.name}
            </p>
            {line.code && <p className="text-[0.85em] tabular-nums">{line.code}</p>}
            <Row label={`${line.quantity} × ${amount.format(line.unit_price)}`} value={amount.format(line.subtotal)} />
          </li>
        ))}
      </ul>

      <section className={`${rule} break-inside-avoid py-2`}>
        {invoice.discount !== 0 && (
          <>
            <Row label="Total" value={amount.format(invoice.subtotal)} />
            <Row label="Remise" value={amount.format(-invoice.discount)} />
          </>
        )}
        <Row label="Net à payer (MRU)" value={amount.format(invoice.total)} className="mt-1 border-y-2 border-black py-1 text-[1.25em] font-extrabold" />
      </section>

      <footer className="break-inside-avoid pt-1 text-center">
        {(header.bank_name || header.bank_account) && (
          <p>Compte bancaire : {[header.bank_name, header.bank_account].filter(Boolean).join(' — ')}</p>
        )}
        <p className="mt-1 font-bold">Merci de votre visite</p>
      </footer>
    </article>
  )
}

/*
 * What the printer gets (see index.css). The @page rule is unnamed, so it does not depend on a browser's support for
 * named pages, and it exists only while an invoice is open. A roll has no fixed page size: none is set (the printer's
 * own applies), without margins, and the column is centred in it.
 */
export function InvoicePrint({ invoice, width }: { invoice: SaleInvoice; width: PaperWidth }) {
  return (
    <div className="invoice-print">
      <style>{width === 'a4' ? '@page { size: A4; margin: 12mm 15mm; }' : '@page { margin: 0; }'}</style>
      <div className={width === 'a4' ? '' : 'px-[1mm] py-[2mm]'}>
        <InvoicePaper invoice={invoice} width={width} />
      </div>
    </div>
  )
}
