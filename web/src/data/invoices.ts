import { client, failServer } from './client'

/* Invoices of sales, on request (071). The number is taken on the server; what an invoice says is frozen. */

export type InvoiceHeader = {
  name: string
  /** The pharmacy's address when the invoice was issued (087); absent on older ones. */
  address?: string | null
  nif: string | null
  phones: string[]
  bank_name: string | null
  bank_account: string | null
}
/** saved false: nothing typed yet, name and phone come from the pharmacy. logo: a data: image. */
export type InvoiceSettings = InvoiceHeader & { saved: boolean; logo: string | null }

export type SaleInvoice = {
  number: string
  issued_at: string
  sold_at: string
  header: InvoiceHeader
  logo: string | null
  /** null: « Client cash ». */
  customer: string | null
  lines: { code: string | null; name: string; quantity: number; unit_price: number; subtotal: number }[]
  subtotal: number
  discount: number
  total: number
  /** Boxes given back after the invoice was issued. */
  returned: 'partial' | 'full' | null
}

export async function getInvoiceSettings(pharmacyId: string): Promise<InvoiceSettings> {
  const { data, error } = await client().rpc('get_invoice_settings', { p_pharmacy_id: pharmacyId })
  if (error) failServer('getInvoiceSettings', error)
  return data as InvoiceSettings
}

/** Owner / co-owner. Errors: not_owner, invalid_input, viewer_read_only, subscription_inactive. */
export async function setInvoiceSettings(pharmacyId: string, input: InvoiceHeader & { logo: string | null }): Promise<void> {
  const { error } = await client().rpc('set_invoice_settings', {
    p_pharmacy_id: pharmacyId,
    p_name: input.name,
    p_nif: input.nif,
    p_phones: input.phones,
    p_bank_name: input.bank_name,
    p_bank_account: input.bank_account,
    p_logo: input.logo,
  })
  if (error) failServer('setInvoiceSettings', error)
}

/** The invoice this sale already has, or null. Never takes a number. */
export async function getSaleInvoice(pharmacyId: string, ticketId: string): Promise<SaleInvoice | null> {
  const { data, error } = await client().rpc('sale_invoice', { p_pharmacy_id: pharmacyId, p_sale_key: ticketId })
  if (error) failServer('getSaleInvoice', error)
  return data as SaleInvoice | null
}

/**
 * Issues it, or returns the existing one. customer: kept only when the invoice is issued now.
 * Errors: sale_not_found, sale_returned, price_missing, invalid_input, viewer_read_only, subscription_inactive.
 */
export async function createSaleInvoice(pharmacyId: string, ticketId: string, customer: string): Promise<SaleInvoice> {
  const { data, error } = await client().rpc('create_sale_invoice', {
    p_pharmacy_id: pharmacyId,
    p_sale_key: ticketId,
    p_customer: customer.trim() || null,
  })
  if (error) failServer('createSaleInvoice', error)
  return data as SaleInvoice
}
