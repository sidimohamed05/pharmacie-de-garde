/* The reservation code (DW-XXXX) as it is typed at the counter. */

const compactCode = (raw: string): string => raw.toUpperCase().replace(/[^0-9A-Z]/g, '')

/** "dw 4821", "4821", "DW-4821" → "DW-4821". */
export function normalizeCode(raw: string): string {
  const compact = compactCode(raw)
  return `DW-${compact.startsWith('DW') ? compact.slice(2) : compact}`
}

/**
 * Input mask: capitals, and the dash put after « DW » by itself (never twice).
 * `raw` and `caret` are the field after the keystroke, `previous` its value before; returns what it should show.
 */
export function maskCode(raw: string, caret: number, previous: string, inputType = ''): { value: string; caret: number } {
  // Backspace on « DW- »: the dash would come back at once, so the W goes with it.
  if (previous === 'DW-' && raw.toUpperCase() === 'DW' && inputType.startsWith('delete')) return { value: 'D', caret: 1 }
  const compact = compactCode(raw)
  if (!compact.startsWith('DW')) return { value: compact, caret: compactCode(raw.slice(0, caret)).length }
  const value = `DW-${compact.slice(2)}`
  const before = compactCode(raw.slice(0, caret)).length
  // Only the dash was erased: the caret steps over it, the next Backspace erases the W.
  if (inputType === 'deleteContentBackward' && raw.toUpperCase() === previous.replace('-', '')) return { value, caret: 2 }
  return { value, caret: before < 2 ? before : before + 1 }
}
