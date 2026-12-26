import { approvePurchase, deletePurchaseDraft, getInternalInvoiceRef, savePurchaseDraft, type PurchaseTerms } from '../../data'
import type { PaymentMethodCode } from '../../data'
import { nouakchottToday } from '../../lib/days'

/** The supplier chosen in « add to stock », with how it is paid. */
export type SupplierChoice = { supplierId: string; terms: PurchaseTerms; dueDate: string; method: PaymentMethodCode }

/**
 * Boxes added to the stock with a supplier and a purchase price: a one-line purchase invoice with an internal number,
 * approved at once. It is the invoice that puts the boxes into the stock, so they also appear in the supplier's
 * statement. Nothing is left behind when it fails.
 */
export async function recordStockPurchase(
  pharmacyId: string,
  choice: SupplierChoice,
  box: { medicineId: string; quantity: number; unitCost: number; price: number; expiresOn: string; batchNo: string },
): Promise<void> {
  const id = crypto.randomUUID()
  const ref = await getInternalInvoiceRef(pharmacyId)
  const version = await savePurchaseDraft(pharmacyId, {
    id,
    supplier_id: choice.supplierId,
    ref,
    date: nouakchottToday(),
    terms: choice.terms,
    due_date: choice.terms === 'credit' ? choice.dueDate : null,
    discount: 0,
    note: '',
    reference: '',
    version: 0,
    lines: [
      {
        id: crypto.randomUUID(),
        medicine_id: box.medicineId,
        new_name: null,
        new_form: null,
        barcode: null,
        quantity: box.quantity,
        free_quantity: 0,
        supplier_code: null,
        public_price: null,
        cost_total: Math.round(box.quantity * box.unitCost * 100) / 100,
        discount_kind: null,
        discount_value: null,
        sale_price: box.price,
        expires_on: box.expiresOn || null,
        batch_no: box.batchNo || null,
      },
    ],
  })
  try {
    await approvePurchase(pharmacyId, id, version, choice.method)
  } catch (e) {
    await deletePurchaseDraft(pharmacyId, id).catch(() => undefined)
    throw e
  }
}
