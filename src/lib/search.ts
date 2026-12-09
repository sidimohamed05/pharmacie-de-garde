/** Case- and accent-insensitive text for search ("paracetamol" finds "Paracétamol"). */
export function fold(text: string): string {
  return text.normalize('NFD').replace(/\p{M}/gu, '').toLowerCase().trim()
}

/** True when any of the fields contains the query (folded). An empty query matches everything. */
export function matchesQuery(query: string, fields: (string | null | undefined)[]): boolean {
  const q = fold(query)
  if (!q) return true
  return fields.some((v) => v && fold(v).includes(q))
}
