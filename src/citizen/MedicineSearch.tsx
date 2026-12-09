import { Pill, Search, X } from 'lucide-react'
import { useId, useMemo, useRef, useState } from 'react'
import { useI18n } from '../i18n/context'
import { matchesQuery } from '../lib/search'
import { medicineLabel, type Medicine } from './data'

const MAX_SUGGESTIONS = 8

/** Medicine search with suggestions from the catalog (combobox pattern, keyboard friendly). */
export function MedicineSearch({
  catalog,
  selected,
  onSelect,
}: {
  catalog: Medicine[]
  selected: Medicine | null
  onSelect: (medicine: Medicine | null) => void
}) {
  const { t } = useI18n()
  const listId = useId()
  const inputRef = useRef<HTMLInputElement>(null)
  const [query, setQuery] = useState('')
  const [open, setOpen] = useState(false)
  const [active, setActive] = useState(0)

  const suggestions = useMemo(
    () => (query.trim() ? catalog.filter((m) => matchesQuery(query, [m.name, m.dci, m.form])).slice(0, MAX_SUGGESTIONS) : []),
    [catalog, query],
  )

  const choose = (m: Medicine) => {
    onSelect(m)
    setQuery('')
    setOpen(false)
  }

  if (selected) {
    return (
      <div className="flex h-12 items-center gap-2 rounded-md border border-accent bg-accent-soft px-3">
        <Pill size={18} aria-hidden="true" className="shrink-0 text-primary" />
        <span className="flex min-w-0 flex-1 flex-col items-start leading-tight">
          <bdi dir="ltr" className="max-w-full truncate font-medium">
            {medicineLabel(selected)}
          </bdi>
          {selected.dci && (
            <bdi dir="ltr" className="max-w-full truncate text-xs text-fg-muted">
              {selected.dci}
            </bdi>
          )}
        </span>
        <button
          type="button"
          aria-label={t.citizen.clearMedicine}
          className="flex size-9 shrink-0 items-center justify-center rounded-md text-fg hover:bg-surface"
          onClick={() => {
            onSelect(null)
            window.setTimeout(() => inputRef.current?.focus(), 0)
          }}
        >
          <X size={18} aria-hidden="true" />
        </button>
      </div>
    )
  }

  const showList = open && query.trim() !== ''

  return (
    <div className="relative">
      <label htmlFor={`${listId}-input`} className="sr-only">
        {t.citizen.searchLabel}
      </label>
      <Search size={18} aria-hidden="true" className="pointer-events-none absolute inset-y-0 start-3 my-auto text-fg-muted" />
      <input
        ref={inputRef}
        id={`${listId}-input`}
        type="search"
        role="combobox"
        aria-expanded={showList}
        aria-controls={listId}
        aria-autocomplete="list"
        aria-activedescendant={showList && suggestions[active] ? `${listId}-${active}` : undefined}
        autoComplete="off"
        placeholder={t.citizen.searchPlaceholder}
        className="h-12 w-full rounded-md border border-line bg-surface ps-10 pe-3 placeholder:text-fg-muted focus-visible:border-primary focus-visible:outline-2 focus-visible:outline-offset-0 focus-visible:outline-primary"
        value={query}
        onChange={(e) => {
          setQuery(e.target.value)
          setActive(0)
          setOpen(true)
        }}
        onFocus={() => setOpen(true)}
        onBlur={() => window.setTimeout(() => setOpen(false), 150)}
        onKeyDown={(e) => {
          if (!showList) return
          if (e.key === 'ArrowDown') {
            e.preventDefault()
            setActive((i) => Math.min(i + 1, suggestions.length - 1))
          } else if (e.key === 'ArrowUp') {
            e.preventDefault()
            setActive((i) => Math.max(i - 1, 0))
          } else if (e.key === 'Enter' && suggestions[active]) {
            e.preventDefault()
            choose(suggestions[active])
          } else if (e.key === 'Escape') {
            setOpen(false)
          }
        }}
      />
      {showList && (
        <ul
          id={listId}
          role="listbox"
          aria-label={t.citizen.searchLabel}
          className="absolute inset-x-0 top-full z-10 mt-1 max-h-80 overflow-y-auto rounded-md border border-line bg-surface"
        >
          {suggestions.length === 0 ? (
            <li className="px-3 py-3 text-sm text-fg-muted">{t.citizen.noMedicineMatch}</li>
          ) : (
            suggestions.map((m, i) => (
              <li
                key={m.id}
                id={`${listId}-${i}`}
                role="option"
                aria-selected={i === active}
                className={`flex cursor-pointer items-center gap-2 px-3 py-2 ${i === active ? 'bg-accent-soft' : ''}`}
                onMouseEnter={() => setActive(i)}
                // mousedown (not click) fires before the input's blur closes the list.
                onMouseDown={(e) => {
                  e.preventDefault()
                  choose(m)
                }}
              >
                <Pill size={16} aria-hidden="true" className="shrink-0 text-primary" />
                <span className="flex min-w-0 flex-col items-start">
                  <bdi dir="ltr" className="max-w-full truncate font-medium">
                    {medicineLabel(m)}
                  </bdi>
                  {m.dci && (
                    <bdi dir="ltr" className="max-w-full truncate text-xs text-fg-muted">
                      {m.dci}
                    </bdi>
                  )}
                </span>
              </li>
            ))
          )}
        </ul>
      )}
    </div>
  )
}
