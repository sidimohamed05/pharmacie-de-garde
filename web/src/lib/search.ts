/** Case- and accent-insensitive text for search ("paracetamol" finds "Paracétamol"). */
export function fold(text: string): string {
  return text.normalize('NFD').replace(/\p{M}/gu, '').toLowerCase().trim()
}

/** The fields of a row as one searchable text: `includes(fold(query))` answers like matchesQuery. */
export function searchText(fields: (string | null | undefined)[]): string {
  return fields.map((v) => (v ? fold(v) : '')).join('\n')
}

/** True when any of the fields contains the query (folded). An empty query matches everything. */
export function matchesQuery(query: string, fields: (string | null | undefined)[]): boolean {
  const q = fold(query)
  if (!q) return true
  return fields.some((v) => v && fold(v).includes(q))
}

/** Medicines of the list that share their name with one from another manufacturer. */
export function namesakeIds(list: { id: string; name: string; holder?: string | null }[]): Set<string> {
  const holders = new Map<string, Set<string>>()
  for (const m of list) {
    const key = fold(m.name)
    holders.set(key, (holders.get(key) ?? new Set()).add(fold(m.holder ?? '')))
  }
  return new Set(list.filter((m) => (holders.get(fold(m.name))?.size ?? 0) > 1).map((m) => m.id))
}
