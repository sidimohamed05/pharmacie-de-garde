/** What a new price of one box does to its line and to the sale, to the cent as the server works it out (077). */
export function priceDiff(line: { quantity: number; unit_price: number; amount: number }, saleTotal: number, price: number) {
  const cents = (n: number) => Math.round(n * 100)
  // The line's share of a discount on the whole ticket (older sales) stays.
  const share = line.quantity * cents(line.unit_price) - cents(line.amount)
  const amount = line.quantity * cents(price) - share
  const delta = amount - cents(line.amount)
  return { amount: amount / 100, delta: delta / 100, total: (cents(saleTotal) + delta) / 100 }
}

/** The new line added to a sale, and the sale's total with it (078). */
export function addedLine(saleTotal: number, quantity: number, price: number) {
  const cents = quantity * Math.round(price * 100)
  return { amount: cents / 100, total: (Math.round(saleTotal * 100) + cents) / 100 }
}

/** The refusals of a price change that need their own words: the general message of the code speaks of something else. */
export function priceErrorKey(code: string) {
  if (code === 'sale_returned') return 'returned'
  if (code === 'debt_not_counted') return 'beforeOpening'
  return null
}
