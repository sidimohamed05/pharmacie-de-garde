import type { Messages } from '../i18n/ar'
import type { ScanInfo } from '../sell/gs1'

/** « Read from the box: expiry …, batch … » — null when the box said neither. */
export function scanNote(t: Messages, info: ScanInfo): string | null {
  const tb = t.barcodes
  if (info.expiry && info.lot) return tb.expiryRead.replace('{expiry}', info.expiry).replace('{lot}', info.lot)
  if (info.expiry) return tb.expiryOnly.replace('{expiry}', info.expiry)
  if (info.lot) return tb.lotOnly.replace('{lot}', info.lot)
  return null
}
