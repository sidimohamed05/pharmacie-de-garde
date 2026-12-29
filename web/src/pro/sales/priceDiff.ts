/** What a new price of one box does to its line and to the sale, to the cent as the server works it out (077). */
export function priceDiff(line: { quantity: number; unit_price: number; amount: number }, saleTotal: number, price: number) {
  const cents = (n: number) => Math.round(n * 100)
  // The line's share of a discount on the whole ticket (older sales) stays.
  const share = line.quantity * cents(line.unit_price) - cents(line.amount)
  const amount = line.quantity * cents(price) - share
  const delta = amount - cents(line.amount)
  return { amount: amount / 100, delta: delta / 100, total: (cents(saleTotal) + delta) / 100 }
}
