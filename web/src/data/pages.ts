/*
 * Reading a long list whole, when the API gives at most `size` rows a request. The first request also asks
 * how many rows there are; the other pages are then asked together, a few at a time, instead of one by one.
 */

export type PageAnswer = { data: unknown; error: unknown; count?: number | null }
export type PageRequest = (from: number, to: number, withCount: boolean) => PromiseLike<PageAnswer>

const PARALLEL = 5

export async function readAllPages<T>(page: PageRequest, fail: (error: unknown) => never, size = 1000): Promise<T[]> {
  const read = async (from: number, withCount = false) => {
    const { data, error, count } = await page(from, from + size - 1, withCount)
    if (error) fail(error)
    return { rows: (data as T[] | null) ?? [], count }
  }
  const first = await read(0, true)
  const all = first.rows
  if (all.length < size) return all

  const starts: number[] = []
  for (let from = size; from < (first.count ?? 0); from += size) starts.push(from)
  let last = first.rows.length
  for (let i = 0; i < starts.length; i += PARALLEL) {
    const answers = await Promise.all(starts.slice(i, i + PARALLEL).map((from) => read(from)))
    for (const { rows } of answers) all.push(...rows)
    last = answers[answers.length - 1].rows.length
  }
  // No count, or rows added meanwhile (the last page came back full): go on one by one.
  while (last === size) {
    const { rows } = await read(all.length)
    all.push(...rows)
    last = rows.length
  }
  return all
}
