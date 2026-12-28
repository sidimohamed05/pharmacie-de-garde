import { archiveSupplier, getSuppliers, saveSupplier, type Supplier } from '../../data'

/** The supplier of a cash purchase whose supplier is not said. Stored data: the same name whatever the interface language. */
export const CASH_SUPPLIER_NAME = 'شراء نقدي'

export const findCashSupplier = (suppliers: readonly Supplier[]) => suppliers.find((s) => s.name.trim() === CASH_SUPPLIER_NAME)

/**
 * Its id, creating it the first time. Archived: the owner / co-owner brings it back; for someone else the server then
 * refuses the invoice (supplier_archived).
 */
export async function cashSupplierId(pharmacyId: string, suppliers: readonly Supplier[], canManage: boolean): Promise<string> {
  let found = findCashSupplier(suppliers)
  if (!found) {
    try {
      return await saveSupplier(pharmacyId, null, {
        name: CASH_SUPPLIER_NAME,
        phone: '',
        address: '',
        bankAccount: '',
        note: '',
        customerNo: '',
        repName: '',
        otherPhones: [],
        terms: 'cash',
        creditDays: null,
      })
    } catch (error) {
      // Created meanwhile on another device.
      found = findCashSupplier(await getSuppliers(pharmacyId))
      if (!found) throw error
    }
  }
  if (found.archived && canManage) await archiveSupplier(pharmacyId, found.id, false)
  return found.id
}
