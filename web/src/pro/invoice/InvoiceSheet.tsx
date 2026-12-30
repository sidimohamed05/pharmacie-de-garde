import { LoaderCircle, Printer, Receipt, TriangleAlert } from 'lucide-react'
import { useEffect, useRef, useState, type FormEvent } from 'react'
import { createPortal } from 'react-dom'
import { Link } from 'react-router'
import { Alert, Button, Form, TextField } from '../../components/Form'
import { createSaleInvoice, getInvoiceSettings, getSaleInvoice, type InvoiceSettings, type SaleInvoice } from '../../data'
import { useI18n } from '../../i18n/context'
import { isNativeApp } from '../../lib/native'
import { proErrorMessage } from '../errors'
import { InvoicePaper, InvoicePrint } from './InvoicePaper'
import { PaperWidthChips } from './PaperWidthChips'
import { invoiceLogo, usePaperWidth } from './paperWidth'

/**
 * « Invoice » of one sale (071). Opening it only reads; a number is taken by the button inside, once. A viewer
 * reads an existing invoice and issues none.
 * printNow (the sale screen): the press that opened the sheet already asked for the invoice, so it is issued and
 * printed at once. With an incomplete header the form stays, since an issued invoice never changes.
 */
export function InvoiceSheet({
  pharmacyId,
  ticketId,
  canIssue,
  canEditHeader,
  printNow = false,
}: {
  pharmacyId: string
  ticketId: string
  canIssue: boolean
  canEditHeader: boolean
  printNow?: boolean
}) {
  const { t } = useI18n()
  const ti = t.invoice
  // undefined: still reading.
  const [invoice, setInvoice] = useState<SaleInvoice | null | undefined>(undefined)
  const [header, setHeader] = useState<InvoiceSettings | null>(null)
  const [customer, setCustomer] = useState('')
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<string | null>(null)
  const printed = useRef(false)
  const [width, setWidth] = usePaperWidth()

  const explain = (e: unknown) => {
    const key = (e as Error).message
    // « sale_returned » has another wording elsewhere (payments, 067).
    return key === 'sale_returned' ? ti.returned : key === 'price_missing' ? ti.priceMissing : proErrorMessage(e, t)
  }

  useEffect(() => {
    let active = true
    getSaleInvoice(pharmacyId, ticketId)
      .then(async (found) => {
        if (!active) return
        if (found || !canIssue) return setInvoice(found)
        const settings = await getInvoiceSettings(pharmacyId)
        if (!active) return
        setHeader(settings)
        if (!printNow || !settings.saved || !settings.nif) return setInvoice(null)
        try {
          const issued = await createSaleInvoice(pharmacyId, ticketId, '')
          if (active) setInvoice(issued)
        } catch (e) {
          if (!active) return
          // The form stays, to try again.
          setInvoice(null)
          setError(explain(e))
        }
      })
      .catch((e: unknown) => active && setError(explain(e)))
    return () => {
      active = false
    }
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [pharmacyId, ticketId, canIssue, printNow, t])

  const issue = async (event: FormEvent) => {
    event.preventDefault()
    setBusy(true)
    setError(null)
    try {
      setInvoice(await createSaleInvoice(pharmacyId, ticketId, customer))
    } catch (e) {
      setError(explain(e))
      setBusy(false)
    }
  }

  // The browser names a saved PDF after the page's title.
  const print = (number: string) => {
    const title = document.title
    document.title = number
    window.addEventListener('afterprint', () => (document.title = title), { once: true })
    window.print()
  }

  useEffect(() => {
    if (!printNow || isNativeApp || !invoice || printed.current) return
    let active = true
    // The logo must be decoded, or it can be missing from the page.
    const logo = new Image()
    logo.src = invoiceLogo(invoice)
    void logo
      .decode()
      .catch(() => {})
      .then(() => {
        if (!active) return
        printed.current = true
        print(invoice.number)
      })
    return () => {
      active = false
    }
  }, [invoice, printNow])

  if (invoice === undefined)
    return error ? (
      <Alert kind="error">{error}</Alert>
    ) : (
      <p role="status" className="inline-flex items-center gap-2 text-slate">
        <LoaderCircle size={18} aria-hidden="true" className="motion-safe:animate-spin" />
        {t.common.loading}
      </p>
    )

  if (invoice)
    return (
      <div className="flex flex-col gap-3">
        {/* The Android app has no print window. */}
        {isNativeApp ? (
          <p className="rounded-card bg-mist p-3 text-sm font-medium">{ti.printOnSite}</p>
        ) : (
          <Button type="button" className="self-start" onClick={() => print(invoice.number)}>
            <Printer size={18} aria-hidden="true" />
            {ti.print}
          </Button>
        )}
        {!isNativeApp && <PaperWidthChips value={width} onChange={setWidth} />}
        <div className="overflow-x-auto rounded-card border border-edge bg-white p-3">
          <InvoicePaper invoice={invoice} width={width} />
        </div>
        {/* What the printer gets: a copy outside the app, alone on the page (see index.css). */}
        {createPortal(<InvoicePrint invoice={invoice} width={width} />, document.body)}
      </div>
    )

  if (!canIssue) return <p className="text-slate">{ti.none}</p>
  return (
    <Form onSubmit={issue} className="flex flex-col gap-4">
      {header && (!header.saved || !header.nif) && (
        <p className="flex items-start gap-2 rounded-card bg-warn-soft p-3 text-sm font-semibold">
          <TriangleAlert size={20} aria-hidden="true" className="shrink-0 text-warn-ink" />
          <span>
            {ti.incomplete}{' '}
            {canEditHeader ? (
              <Link to="/pro/settings" className="text-teal-dark underline">
                {ti.fill}
              </Link>
            ) : (
              ti.askOwner
            )}
          </span>
        </p>
      )}
      <TextField label={ti.customer} hint={ti.customerHint} maxLength={120} dir="auto" autoComplete="off" value={customer} onChange={(e) => setCustomer(e.target.value)} />
      <p className="text-sm text-slate">{ti.once}</p>
      {error && <Alert kind="error">{error}</Alert>}
      <Button type="submit" loading={busy} loadingLabel={t.common.loading}>
        <Receipt size={18} aria-hidden="true" />
        {ti.get}
      </Button>
    </Form>
  )
}
