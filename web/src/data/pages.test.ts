import assert from 'node:assert/strict'
import { test } from 'node:test'
import { readAllPages, type PageRequest } from './pages.ts'

const fail = (e: unknown): never => {
  throw e
}

/** A server of `total` numbered rows; `counted` false = it gives no count. */
function server(total: number, counted = true) {
  const asked: number[] = []
  const page: PageRequest = async (from, to, withCount) => {
    asked.push(from)
    const data = Array.from({ length: Math.max(0, Math.min(to + 1, total) - from) }, (_, i) => from + i)
    return { data, error: null, count: withCount && counted ? total : null }
  }
  return { page, asked }
}

for (const counted of [true, false])
  for (const total of [0, 1, 9, 10, 11, 20, 95, 200]) {
    test(`${total} rows, pages of 10, ${counted ? 'with' : 'without'} count: every row once, in order`, async () => {
      const s = server(total, counted)
      assert.deepEqual(await readAllPages<number>(s.page, fail, 10), Array.from({ length: total }, (_, i) => i))
      assert.equal(new Set(s.asked).size, s.asked.length)
    })
  }

test('with the count, 95 rows ask exactly 10 pages', async () => {
  const s = server(95)
  await readAllPages(s.page, fail, 10)
  assert.equal(s.asked.length, 10)
})

test('rows added after the count are read too', async () => {
  let total = 30
  const rows = await readAllPages<number>(
    async (from, to, withCount) => {
      const count = withCount ? total : null
      const data = Array.from({ length: Math.max(0, Math.min(to + 1, total) - from) }, (_, i) => from + i)
      if (withCount) total = 45
      return { data, error: null, count }
    },
    fail,
    10,
  )
  assert.equal(rows.length, 45)
})

test('an error stops the reading', async () => {
  await assert.rejects(readAllPages(async () => ({ data: null, error: new Error('down') }), fail, 10), /down/)
})
