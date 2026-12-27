import { Boxes, Search, TrendingUp } from 'lucide-react'
import { useEffect, useId, useMemo, useRef, useState, type ReactNode, type Ref } from 'react'
import { useBestSellers } from '../hooks/useBestSellers'
import { useDebounced } from '../hooks/useDebounced'
import { useI18n } from '../i18n/context'
import { buildSuggestIndex, suggest, suggestExact, SUGGEST_DELAY_MS, SUGGEST_LIMIT, SUGGEST_MIN, type Suggestible, type Suggestion } from '../lib/suggest'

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
  prominent,
  inputRef,
  end,
  onSubmitText,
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
  /** The main box of a screen: tall teal frame, and the list drops over the page, closing when the box is left. */
  prominent?: boolean
  inputRef?: Ref<HTMLInputElement>
  /** A button inside the box, at its end. */
  end?: ReactNode
  /** Enter: true when the text was used as it is (a barcode) instead of picking a suggestion. */
  onSubmitText?: (text: string) => boolean
}) {
  const { t, dir } = useI18n()
  const ts = t.suggest
  const id = useId()
  const listId = `${id}-list`
  const soldRank = useBestSellers(pharmacyId)
  const index = useMemo(() => buildSuggestIndex(items), [items])
  const settled = useDebounced(value.trim(), SUGGEST_DELAY_MS)
  // The exact matches at once; those found despite a typing mistake are added under them a moment later.
  const exact = useMemo(
    () => suggestExact(index, settled, { stockIds, soldRank }, limit),
    [index, settled, stockIds, soldRank, limit],
  )
  const [completed, setCompleted] = useState<{ of: typeof exact; results: Suggestion<T>[] } | null>(null)
  useEffect(() => {
    const complete = exact.complete
    if (!complete) return
    // After the screen has shown the exact matches (and given up if another letter arrives first).
    const timer = window.setTimeout(() => setCompleted({ of: exact, results: complete() }), 30)
    return () => window.clearTimeout(timer)
  }, [exact])
  const whole = completed?.of === exact ? completed.results : null
  const results = whole ?? exact.results
  const pending = exact.complete !== null && whole === null
  // The highlighted row follows the answer: back to the first one when it changes (not when rows are added under it).
  const [active, setActive] = useState({ forResults: exact, row: 0 })
  const row = active.forResults === exact ? active.row : 0
  const listRef = useRef<HTMLUListElement>(null)
  // Prominent box only: the list is open while the box has the focus, until Escape.
  const [open, setOpen] = useState(false)
  const choosable = (s: Suggestion<T>) => !disabledIds?.has(s.item.id)

  useEffect(() => {
    listRef.current?.querySelector('[aria-selected="true"]')?.scrollIntoView({ block: 'nearest' })
  }, [row, exact])

  const move = (step: number) => {
    if (results.length === 0) return
    setActive({ forResults: exact, row: (row + step + results.length) % results.length })
  }
  const pick = (s: Suggestion<T> | undefined) => {
    if (s && choosable(s)) onPick(s.item)
  }
  const typing = value.trim() !== settled // the answer for the last letters is not computed yet
  const showList = settled.length >= SUGGEST_MIN && value.trim().length >= SUGGEST_MIN && (!prominent || open)
  const height = size === 'lg' ? 'h-12' : 'h-11'
  const frame = prominent
    ? `search-prominent h-13 border-2 border-teal text-base ${end ? 'pe-13' : 'pe-3'} focus-visible:outline-teal`
    : `${height} border border-edge pe-3 focus-visible:border-navy focus-visible:outline-navy`
  const dropdown = prominent ? 'absolute inset-x-0 top-full z-10 mt-1 max-h-[min(26rem,45dvh)] shadow-float' : 'max-h-[26rem]'
  const empty = prominent
    ? 'absolute inset-x-0 top-full z-10 mt-1 rounded-control border border-edge bg-white p-3 text-sm text-slate shadow-float'
    : 'text-sm text-slate'

  const list = showList ? (
    results.length === 0 ? (
      !typing && !pending && <div className={empty} onMouseDown={(e) => e.preventDefault()}>{noMatch ?? ts.noMatch}</div>
    ) : (
      <ul
        ref={listRef}
        id={listId}
        role="listbox"
        aria-label={ts.listLabel}
        className={`${dropdown} divide-y divide-edge overflow-y-auto rounded-control border border-edge bg-white`}
        // The scrollbar must not take the focus away from the box.
        onMouseDown={(e) => e.preventDefault()}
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
              onMouseMove={() => !selected && setActive({ forResults: exact, row: i })}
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
  )

  return (
    <div className="flex flex-col gap-2">
      <div className="flex flex-col gap-1">
        {label && (
          <label htmlFor={`${id}-input`} className="text-sm font-medium">
            {label}
          </label>
        )}
        <div className="relative">
          <Search size={prominent ? 20 : 18} aria-hidden="true" className={`pointer-events-none absolute inset-y-0 start-3 my-auto ${prominent ? 'text-teal-dark' : 'text-slate'}`} />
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
            ref={inputRef}
            value={value}
            onChange={(e) => {
              setOpen(true)
              onChange(e.target.value)
            }}
            onFocus={() => setOpen(true)}
            onBlur={() => setOpen(false)}
            onKeyDown={(e) => {
              if (e.key === 'ArrowDown') {
                e.preventDefault()
                move(1)
              } else if (e.key === 'ArrowUp') {
                e.preventDefault()
                move(-1)
              } else if (e.key === 'Escape' && prominent) {
                e.preventDefault()
                if (showList) setOpen(false)
                else onChange('')
              } else if (e.key === 'Enter') {
                const text = e.currentTarget.value.trim()
                if (onSubmitText?.(text)) return e.preventDefault()
                // Enter typed faster than the suggestions: answer for what is written now, not for the old letters.
                const shown = text === settled ? results[row] : undefined
                const best = shown ?? (text === settled && !pending ? undefined : suggest(index, text, { stockIds, soldRank }, limit)[0])
                if (!best) return
                e.preventDefault()
                pick(best)
              }
            }}
            className={`${frame} w-full rounded-control bg-white ps-10 text-ellipsis text-navy placeholder:text-slate focus-visible:outline-2 focus-visible:outline-offset-0`}
          />
          {end && <div className="absolute inset-y-0 end-1 flex items-center">{end}</div>}
          {prominent && list}
        </div>
        {hint && <p className="text-sm text-slate">{hint}</p>}
      </div>
      {!prominent && list}
      {showList && results.length > 0 && (
        <p className="hidden text-xs text-slate md:block" dir={dir}>
          {ts.keyboardHint}
        </p>
      )}
    </div>
  )
}
