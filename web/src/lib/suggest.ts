import { fold } from './search.ts'

/*
 * Predictive medicine names (pharmacist side). Runs in the browser on the catalog already loaded
 * (stock, add sheet, import review): no request while typing, so it stays fast on a weak connection.
 *
 * Matching: case and accents ignored (fold), every word typed must start or be contained in the name,
 * the active ingredient or the manufacturer. If that finds fewer than the limit, typing mistakes are
 * tolerated with trigram similarity (same idea as pg_trgm, threshold 0.4 like the server's search).
 *
 * Order: my stock first, then what my pharmacy sells most, then the national registry. Inside a
 * group: better match first (starts with > contains > similar), then the best seller, then name.
 */

export type Suggestible = {
  id: string
  name: string
  dci?: string | null
  form?: string | null
  holder?: string | null
  barcode?: string | null
}

export type SuggestContext = {
  /** Medicines in this pharmacy's stock. */
  stockIds: ReadonlySet<string>
  /** Best sellers of this pharmacy: medicine id → rank (1 = sells the most). */
  soldRank: ReadonlyMap<string, number>
}

export type Tier = 'stock' | 'sold' | 'registry'

export type Suggestion<T extends Suggestible> = { item: T; tier: Tier }

export const SUGGEST_MIN = 2
export const SUGGEST_LIMIT = 10
export const SUGGEST_DELAY_MS = 80
/** Same threshold as the server's typing-mistake search (search_medicines). */
const SIMILARITY_MIN = 0.4

type Entry<T> = {
  item: T
  /** Folded searchable text (name, active ingredient, form and dose, manufacturer, barcode). */
  text: string
  /** Folded name. */
  name: string
  /** Folded words of the name and the active ingredient. */
  words: string[]
}

/*
 * The same words (« 500 », « mg », an active ingredient) come back in thousands of medicines, and the same
 * typed words from one letter to the next: what was computed once for them is kept with the index.
 */
type Memo = {
  /** Trigrams of a word, or of the start of a word. */
  grams: Map<string, Set<string>>
  /** Typed word → name word → how near they are. */
  near: Map<string, Map<string, number>>
}

export type SuggestIndex<T extends Suggestible> = { entries: Entry<T>[]; memo: Memo }

/** Typed words whose results are kept (the oldest is dropped). */
const NEAR_KEPT = 8

const wordsOf = (text: string) => text.split(/[^\p{L}\p{N}]+/u).filter(Boolean)

export function buildSuggestIndex<T extends Suggestible>(items: readonly T[]): SuggestIndex<T> {
  return {
    memo: { grams: new Map(), near: new Map() },
    entries: items.map((item) => {
      const name = fold(item.name)
      return {
        item,
        name,
        text: fold([item.name, item.dci, item.form, item.holder, item.barcode].filter(Boolean).join(' ')),
        words: wordsOf(fold([item.name, item.dci].filter(Boolean).join(' '))),
      }
    }),
  }
}

/** Trigrams of a word, padded like pg_trgm (two spaces before, one after). */
export function trigrams(word: string): Set<string> {
  const padded = `  ${word} `
  const out = new Set<string>()
  for (let i = 0; i + 3 <= padded.length; i++) out.add(padded.slice(i, i + 3))
  return out
}

/** Share of the trigrams the two sets have in common (0..1), like pg_trgm's similarity. */
export function similarity(a: Set<string>, b: Set<string>): number {
  if (a.size === 0 || b.size === 0) return 0
  let common = 0
  for (const g of a) if (b.has(g)) common++
  return common / (a.size + b.size - common)
}

function gramsOf(memo: Memo, text: string): Set<string> {
  let grams = memo.grams.get(text)
  if (!grams) memo.grams.set(text, (grams = trigrams(text)))
  return grams
}

/**
 * How near a typed word is to a name word. A word still being typed is compared with the start of
 * the name word of the same length, so "dolirpane" and "doliprn" both find "doliprane".
 */
function nearness(memo: Memo, typed: string, word: string): number {
  const typedGrams = gramsOf(memo, typed)
  let best = similarity(typedGrams, gramsOf(memo, word))
  if (word.length > typed.length) best = Math.max(best, similarity(typedGrams, gramsOf(memo, word.slice(0, typed.length + 1))))
  return best
}

/** The nearness of `typed` to every name word seen so far. */
function nearTo(memo: Memo, typed: string): Map<string, number> {
  let known = memo.near.get(typed)
  if (!known) {
    if (memo.near.size >= NEAR_KEPT) memo.near.delete(memo.near.keys().next().value!)
    memo.near.set(typed, (known = new Map()))
  }
  return known
}

/** Match quality inside a group: 0 starts with the text, 1 a word starts with it, 2 contains it, 3 similar. */
type Quality = 0 | 1 | 2 | 3

function strictQuality<T>(entry: Entry<T>, query: string, typedWords: string[]): Quality | null {
  if (!typedWords.every((w) => entry.text.includes(w))) return null
  if (entry.name.startsWith(query)) return 0
  if (typedWords.every((w) => entry.words.some((x) => x.startsWith(w)))) return 1
  return 2
}

function fuzzyScore<T>(memo: Memo, entry: Entry<T>, typedWords: string[], known: Map<string, number>[]): number {
  let total = 0
  for (let t = 0; t < typedWords.length; t++) {
    let best = 0
    for (const word of entry.words) {
      let near = known[t].get(word)
      if (near === undefined) known[t].set(word, (near = nearness(memo, typedWords[t], word)))
      if (near > best) best = near
    }
    if (best < SIMILARITY_MIN) return 0
    total += best
  }
  return total / typedWords.length
}

const TIER_ORDER: Record<Tier, number> = { stock: 0, sold: 1, registry: 2 }

export type ExactSuggestions<T extends Suggestible> = {
  /** The exact matches: the first rows of the answer. */
  results: Suggestion<T>[]
  /** The whole answer (the same rows, then those found despite a typing mistake); null: `results` is it. */
  complete: (() => Suggestion<T>[]) | null
}

/**
 * The quick half of `suggest`, shown at once; `complete` does the slower search for typing mistakes,
 * which only adds rows after these.
 */
export function suggestExact<T extends Suggestible>(
  index: SuggestIndex<T>,
  typed: string,
  context: SuggestContext,
  limit = SUGGEST_LIMIT,
): ExactSuggestions<T> {
  const none: ExactSuggestions<T> = { results: [], complete: null }
  const query = fold(typed)
  if (query.length < SUGGEST_MIN) return none
  const typedWords = wordsOf(query)
  if (typedWords.length === 0) return none

  const tierOf = (id: string): Tier => (context.stockIds.has(id) ? 'stock' : context.soldRank.has(id) ? 'sold' : 'registry')
  const rankOf = (id: string) => context.soldRank.get(id) ?? Number.MAX_SAFE_INTEGER

  type Hit = { suggestion: Suggestion<T>; quality: Quality; near: number }
  const strict: Hit[] = []
  for (const entry of index.entries) {
    const quality = strictQuality(entry, query, typedWords)
    if (quality !== null) strict.push({ suggestion: { item: entry.item, tier: tierOf(entry.item.id) }, quality, near: 0 })
  }
  const order = (a: Hit, b: Hit) =>
    TIER_ORDER[a.suggestion.tier] - TIER_ORDER[b.suggestion.tier] ||
    a.quality - b.quality ||
    b.near - a.near ||
    rankOf(a.suggestion.item.id) - rankOf(b.suggestion.item.id) ||
    a.suggestion.item.name.localeCompare(b.suggestion.item.name) ||
    (a.suggestion.item.form ?? '').localeCompare(b.suggestion.item.form ?? '')
  strict.sort(order)
  const out = strict.slice(0, limit)
  const results = out.map((h) => h.suggestion)
  if (out.length >= limit || typedWords.join('').length < 3) return { results, complete: null }

  // Not enough exact matches: tolerate typing mistakes. They come after every exact match.
  const complete = () => {
    const seen = new Set(strict.map((h) => h.suggestion.item.id))
    const fuzzy: Hit[] = []
    const known = typedWords.map((w) => nearTo(index.memo, w))
    for (const entry of index.entries) {
      if (seen.has(entry.item.id)) continue
      const near = fuzzyScore(index.memo, entry, typedWords, known)
      if (near > 0) fuzzy.push({ suggestion: { item: entry.item, tier: tierOf(entry.item.id) }, quality: 3, near })
    }
    fuzzy.sort(order)
    return results.concat(fuzzy.slice(0, limit - out.length).map((h) => h.suggestion))
  }
  return { results, complete }
}

/** At most `limit` medicines for what is typed, in the order described at the top of the file. */
export function suggest<T extends Suggestible>(
  index: SuggestIndex<T>,
  typed: string,
  context: SuggestContext,
  limit = SUGGEST_LIMIT,
): Suggestion<T>[] {
  const exact = suggestExact(index, typed, context, limit)
  return exact.complete ? exact.complete() : exact.results
}

/** Rank map for `suggest` from a best-sellers list (already sorted, best first). */
export function soldRankOf(ids: readonly string[]): Map<string, number> {
  return new Map(ids.map((id, i) => [id, i + 1]))
}
