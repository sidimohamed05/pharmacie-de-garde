import { downloadBlob } from '../pro/import/template'
import { isNativeApp } from './native'

/**
 * Gives the file to the user: a download on the site; in the Android app, where a WebView often
 * ignores downloads, the system share sheet first (save to Drive / Files, send by WhatsApp), and a
 * download as the fallback.
 */
export async function saveFile(blob: Blob, fileName: string): Promise<void> {
  if (isNativeApp && typeof navigator.canShare === 'function') {
    const file = new File([blob], fileName, { type: blob.type })
    if (navigator.canShare({ files: [file] })) {
      try {
        await navigator.share({ files: [file], title: fileName })
        return
      } catch (error) {
        if (error instanceof DOMException && error.name === 'AbortError') return // the user closed the sheet
      }
    }
  }
  downloadBlob(blob, fileName)
}
