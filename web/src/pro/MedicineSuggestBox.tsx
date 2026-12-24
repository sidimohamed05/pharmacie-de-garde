import { Boxes, Search, TrendingUp } from 'lucide-react'
import { useEffect, useId, useMemo, useRef, useState, type ReactNode } from 'react'
import { useBestSellers } from '../hooks/useBestSellers'
import { useDebounced } from '../hooks/useDebounced'
import { useI18n } from '../i18n/context'
import { buildSuggestIndex, suggest, SUGGEST_DELAY_MS, SUGGEST_LIMIT, SUGGEST_MIN, type Suggestible, type Suggestion } from '../lib/suggest'

/**
 * A box where the pharmacist types a medicine name: suggestions from the second letter, typing
 * mistakes tolerated, accents and case ignored (lib/suggest.ts). Arrows + Enter on a computer,
 * a touch on a phone. Used wherever a medicine name is typed (add, sell by name, import review).
 *
 * `items` is the universe to search (the pharmacy catalog, or its stock); `stockIds` marks the
 * medicines in this pharmacy's stock, which come first, then its best sellers, then the rest.
 */
export function MedicineSuggestBox<T extends Suggestible>({
  pharmacyId,
  items,
  stockIds,
  value,
  onChange,
  onPick,
  label,
  hint,
  placeholder,
  autoFocus,
  size = 'md',
  disabledIds,
  renderEnd,
  noMatch,
  idleHint,
  limit = SUGGEST_LIMIT,
}: {
  pharmacyId: string
  items: readonly T[]
  stockIds: ReadonlySet<string>
  value: string
  onChange: (text: string) => void
  onPick: (item: T) => void
  /** Visible label; without it, `placeholder` is the accessible name. */
  label?: string
  hint?: ReactNode
  placeholder: string
  autoFocus?: boolean
  size?: 'md' | 'lg'
  /** Shown but not choosable (e.g. already in stock). */
  disabledIds?: ReadonlySet<string>
  /** Extra content at the end of a row (quantity, « already in stock »…). */
  renderEnd?: (item: T) => ReactNode
  noMatch?: ReactNode
  idleHint?: ReactNode
  limit?: number
}) {
  const { t, dir } = useI18n()
  const ts = t.suggest
  const id = useId()
  const listId = `${id}-list`
  const soldRank = useBestSellers(pharmacyId)
  const index = useMemo(() => buildSuggestIndex(items), [items])
  const settled = useDebounced(value.trim(), SUGGEST_DELAY_MS)
  const results = useMemo(
    () => suggest(index, settled, { stockIds, soldRank }, limit),
    [index, settled, stockIds, soldRank, limit],
  )
  // The highlighted row follows the results: back to the first one when they change.
  const [active, setActive] = useState({ forResults: results, row: 0 })
  const row = active.forResults === results ? active.row : 0
  const listRef = useRef<HTMLUListElement>(null)
  const choosable = (s: Suggestion<T>) => !disabledIds?.has(s.item.id)

  useEffect(() => {
    listRef.current?.querySelector('[aria-selected="true"]')?.scrollIntoView({ block: 'nearest' })
  }, [row, results])

  const move = (step: number) => {
    if (results.length === 0) return
    setActive({ forResults: results, row: (row + step + results.length) % results.length })
  }
  const pick = (s: Suggestion<T> | undefined) => {
    if (s && choosable(s)) onPick(s.item)
  }
  const typing = value.trim() !== settled // the answer for the last letters is not computed yet
  const showList = settled.length >= SUGGEST_MIN && value.trim().length >= SUGGEST_MIN
  const height = size === 'lg' ? 'h-12' : 'h-11'

  return (
    <div className="flex flex-col gap-2">
      <div className="flex flex-col gap-1">
        {label && (
          <label htmlFor={`${id}-input`} className="text-sm font-medium">
            {label}
          </label>
        )}
        <div className="relative">
          <Search size={18} aria-hidden="true" className="pointer-events-none absolute inset-y-0 start-3 my-auto text-slate" />
          <input
            id={`${id}-input`}
            type="text"
            role="combobox"
            aria-expanded={showList && results.length > 0}
            aria-controls={listId}
            aria-autocomplete="list"
            aria-activedescendant={showList && results[row] ? `${id}-opt-${row}` : undefined}
            aria-label={label ? undefined : placeholder}
            placeholder={placeholder}
            autoComplete="off"
            autoCorrect="off"
            spellCheck={false}
            enterKeyHint="search"
            autoFocus={autoFocus}
            value={value}
            onChange={(e) => onChange(e.target.value)}
            onKeyDown={(e) => {
              if (e.key === 'ArrowDown') {
                e.preventDefault()
                move(1)
              } else if (e.key === 'ArrowUp') {
                e.preventDefault()
                move(-1)
              } else if (e.key === 'Enter' && showList && results[row]) {
                e.preventDefault()
                pick(results[row])
              }
            }}
            className={`${height} w-full rounded-control border border-edge bg-white ps-10 pe-3 text-navy placeholder:text-slate focus-visible:border-navy focus-visible:outline-2 focus-visible:outline-offset-0 focus-visible:outline-navy`}
          />
        </div>
        {hint && <p className="text-sm text-slate">{hint}</p>}
      </div>
      {showList ? (
        results.length === 0 ? (
          !typing && <p className="text-sm text-slate">{noMatch ?? ts.noMatch}</p>
        ) : (
          <ul
            ref={listRef}
            id={listId}
            role="listbox"
            aria-label={ts.listLabel}
            className="max-h-[26rem] divide-y divide-edge overflow-y-auto rounded-control border border-edge bg-white"
          >
            {results.map((s, i) => {
              const disabled = !choosable(s)
              const selected = i === row
              return (
                <li
                  key={s.item.id}
                  id={`${id}-opt-${i}`}
                  role="option"
                  aria-selected={selected}
                  aria-disabled={disabled || undefined}
                  className={`flex min-h-12 shrink-0 items-center justify-between gap-3 px-3 py-2.5 ${
                    disabled ? 'cursor-default' : 'cursor-pointer'
                  } ${selected && !disabled ? 'bg-teal-soft' : !disabled ? 'hover:bg-teal-soft' : ''}`}
                  onMouseMove={() => !selected && setActive({ forResults: results, row: i })}
                  // mousedown, not click: the box keeps its focus (the phone keyboard stays open until the choice).
                  onMouseDown={(e) => e.preventDefault()}
                  onClick={() => pick(s)}
                >
                  <span className="flex min-w-0 flex-1 flex-col items-start gap-0.5">
                    <bdi dir="auto" className="block max-w-full font-semibold leading-normal break-words text-navy">
                      {s.item.name}
                    </bdi>
                    {s.item.form && (
                      <bdi dir="auto" className="block max-w-full text-sm leading-normal break-words text-navy">
                        {s.item.form}
                      </bdi>
                    )}
                    {s.item.holder && (
                      <bdi dir="auto" className="block max-w-full text-xs leading-normal break-words text-slate">
                        {s.item.holder}
                      </bdi>
                    )}
                  </span>
                  <span className="flex shrink-0 flex-col items-end gap-1 whitespace-nowrap text-xs font-medium leading-normal text-slate">
                    {s.tier === 'stock' && (
                      <span className="inline-flex items-center gap-1 text-teal-dark">
                        <Boxes size={14} aria-hidden="true" />
                        {ts.inMyStock}
                      </span>
                    )}
                    {s.tier === 'sold' && (
                      <span className="inline-flex items-center gap-1">
                        <TrendingUp size={14} aria-hidden="true" />
                        {ts.bestSeller}
                      </span>
                    )}
                    {renderEnd?.(s.item)}
                  </span>
                </li>
              )
            })}
          </ul>
        )
      ) : (
        idleHint && <p className="text-sm text-slate">{idleHint}</p>
      )}
      {showList && results.length > 0 && (
        <p className="hidden text-xs text-slate md:block" dir={dir}>
          {ts.keyboardHint}
        </p>
      )}
    </div>
  )
}
