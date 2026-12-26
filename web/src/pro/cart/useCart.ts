import { useCallback, useEffect, useState } from 'react'
import type { SellItem } from '../../data'
import { parseAmount } from '../../lib/amount'
import { parsePrice } from '../price'
import { cents, fromCents } from './money'

/*
 * The cart of one pharmacy, kept on this device so that closing the page by mistake loses nothing.
 * `key` is the future ticket's id: it changes with every edit, so a key already recorded by the server is
 * only ever sent again with the very same content.
 */
export type CartLine = { medicine_id: string; quantity: number; /** Typed price; null = the registered one. */ price: string | null }
export type Cart = { key: string; lines: CartLine[]; discount: string; percent: boolean }

export const MAX_LINES = 50
export const MAX_BOXES = 100

const empty = (): Cart => ({ key: crypto.randomUUID(), lines: [], discount: '', percent: false })

function read(storageKey: string): Cart {
  try {
    const saved = JSON.parse(localStorage.getItem(storageKey) ?? 'null') as Cart | null
    return saved && Array.isArray(saved.lines) && saved.key ? saved : empty()
  } catch {
    return empty()
  }
}

export function useCart(pharmacyId: string) {
  const storageKey = `dawai-cart-${pharmacyId}`
  const [cart, setCart] = useState<Cart>(() => read(storageKey))

  useEffect(() => {
    try {
      if (cart.lines.length === 0) localStorage.removeItem(storageKey)
      else localStorage.setItem(storageKey, JSON.stringify(cart))
    } catch {
      // Storage unavailable: the cart lasts as long as the page.
    }
  }, [cart, storageKey])

  const edit = useCallback((change: (c: Cart) => Cart) => setCart((c) => ({ ...change(c), key: crypto.randomUUID() })), [])

  const add = useCallback(
    (medicineId: string) =>
      edit((c) =>
        c.lines.some((l) => l.medicine_id === medicineId)
          ? { ...c, lines: c.lines.map((l) => (l.medicine_id === medicineId ? { ...l, quantity: Math.min(MAX_BOXES, l.quantity + 1) } : l)) }
          : { ...c, lines: [...c.lines, { medicine_id: medicineId, quantity: 1, price: null }].slice(0, MAX_LINES) },
      ),
    [edit],
  )
  const update = useCallback(
    (medicineId: string, patch: Partial<CartLine>) => edit((c) => ({ ...c, lines: c.lines.map((l) => (l.medicine_id === medicineId ? { ...l, ...patch } : l)) })),
    [edit],
  )
  const remove = useCallback((medicineId: string) => edit((c) => ({ ...c, lines: c.lines.filter((l) => l.medicine_id !== medicineId) })), [edit])
  const setDiscount = useCallback((discount: string, percent: boolean) => edit((c) => ({ ...c, discount, percent })), [edit])
  const clear = useCallback(() => setCart(empty()), [])

  return { cart, add, update, remove, setDiscount, clear }
}

export type PricedLine = CartLine & {
  item: SellItem
  /** Registered price (null: none yet). */
  list: number | null
  /** Price of one box for this sale (null: must be typed). */
  unit: number | null
  amount: number
}

export type Totals = {
  lines: PricedLine[]
  subtotal: number
  /** MRU off the ticket (from the amount or the percentage typed). */
  discount: number
  total: number
  /** At registered prices. */
  listTotal: number
  /** Why the sale cannot be recorded, or null. */
  problem: null | 'empty' | 'price' | 'stock' | 'discount' | 'raise' | 'limit'
}

export function totals(cart: Cart, items: Map<string, SellItem>, rights: { canEdit: boolean; maxDiscount: number; manager: boolean }): Totals {
  const lines: PricedLine[] = []
  for (const l of cart.lines) {
    const item = items.get(l.medicine_id)
    if (!item) continue
    const list = item.sale_price
    const typed = l.price === null ? null : parsePrice(l.price)
    // A price is only typed by who may change it, or when there is none.
    const unit = l.price !== null && (rights.canEdit || list === null) ? typed : list
    lines.push({ ...l, item, list, unit, amount: unit === null ? 0 : fromCents(cents(unit) * l.quantity) })
  }
  const subtotalCents = lines.reduce((n, l) => n + cents(l.amount), 0)
  const listCents = lines.reduce((n, l) => n + cents(l.list ?? l.unit ?? 0) * l.quantity, 0)
  const typed = rights.canEdit && cart.discount.trim() !== '' ? parseAmount(cart.discount) : 0
  const discountCents = typed === null ? -1 : cart.percent ? Math.round((subtotalCents * typed) / 100) : cents(typed)
  const totalCents = subtotalCents - Math.max(0, discountCents)

  let problem: Totals['problem'] = null
  if (lines.length === 0) problem = 'empty'
  else if (lines.some((l) => l.unit === null)) problem = 'price'
  else if (lines.some((l) => l.quantity > l.item.quantity)) problem = 'stock'
  else if (discountCents < 0 || discountCents >= subtotalCents) problem = 'discount'
  else if (!rights.manager && lines.some((l) => l.list !== null && l.unit! > l.list)) problem = 'raise'
  else if (!rights.manager && listCents - totalCents > Math.round((listCents * rights.maxDiscount) / 100)) problem = 'limit'

  return {
    lines,
    subtotal: fromCents(subtotalCents),
    discount: fromCents(Math.max(0, discountCents)),
    total: fromCents(totalCents),
    listTotal: fromCents(listCents),
    problem,
  }
}
