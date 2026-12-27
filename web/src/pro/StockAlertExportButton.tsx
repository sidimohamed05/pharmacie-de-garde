import { getStockAlertExport } from '../data'
import { useI18n } from '../i18n/context'
import { buildWorkbook } from '../lib/xlsx'
import { ExcelButton } from './ExcelButton'
import { downloadBlob } from './import/template'

/** Excel file of what is expired, expiring soon or out of stock (070). */
export function StockAlertExportButton({ pharmacyId }: { pharmacyId: string }) {
  const { t, lang } = useI18n()
  const x = t.expiry.export
  const run = async () => {
    const rows = await getStockAlertExport(pharmacyId)
    const blob = await buildWorkbook([
      {
        name: x.sheet,
        rightToLeft: lang === 'ar',
        headers: x.headers,
        textColumns: [2, 5],
        rows: rows.map((r) => [r.name, r.form, r.barcode, r.quantity, r.batch_quantity, r.batch_no, r.expires_on, r.supplier, x.states[r.status]]),
      },
    ])
    downloadBlob(blob, `dawai-stock-alerts-${new Date().toISOString().slice(0, 10)}.xlsx`)
  }
  return <ExcelButton label={x.button} run={run} />
}
