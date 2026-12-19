import { Pill, ScanBarcode, Search } from 'lucide-react'
import { useId, useMemo, useState } from 'react'
import { IconButton } from '../../components/ui/IconButton'
import type { Medicine } from '../../data'
import { useI18n } from '../../i18n/context'
import { matchesQuery } from '../../lib/search'

const MAX_SUGGESTIONS = 8

function medicineLabel(m: Pick<Medicine, 'name' | 'form'>): string {
  return m.form ? `${m.name} · ${m.form}` : m.name
}

/** Search field of the floating card: suggestions from the catalog (combobox) + barcode button. */
export function HomeSearch({
  catalog,
  onSelect,
  onScan,
}: {
  catalog: Medicine[]
  onSelect: (medicine: Medicine) => void
  onScan: () => void
}) {
  const { t } = useI18n()
  const listId = useId()
  const [query, setQuery] = useState('')
  const [open, setOpen] = useState(false)
  const [active, setActive] = useState(0)

  const suggestions = useMemo(
    () => (query.trim() ? catalog.filter((m) => matchesQuery(query, [m.name, m.dci, m.form])).slice(0, MAX_SUGGESTIONS) : []),
    [catalog, query],
  )
  const showList = open && query.trim() !== ''

  const choose = (m: Medicine) => {
    setOpen(false)
    onSelect(m)
  }

  return (
    <div className="relative">
      <label htmlFor={`${listId}-input`} className="sr-only">
        {t.home.searchLabel}
      </label>
      <div className="flex h-13 items-center gap-2.5 rounded-2xl bg-mist ps-3.5 pe-1 focus-within:outline-2 focus-within:outline-teal">
        <Search size={20} strokeWidth={2.4} className="shrink-0 text-teal" aria-hidden="true" />
        <input
          id={`${listId}-input`}
          type="search"
          role="combobox"
          aria-expanded={showList}
          aria-controls={listId}
          aria-autocomplete="list"
          aria-activedescendant={showList && suggestions[active] ? `${listId}-${active}` : undefined}
          autoComplete="off"
          enterKeyHint="search"
          placeholder={t.home.searchPlaceholder}
          className="h-full min-w-0 flex-1 bg-transparent text-[15px] font-medium text-navy outline-none placeholder:text-slate [&::-webkit-search-cancel-button]:hidden"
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
        <IconButton variant="dark" icon={ScanBarcode} label={t.home.scan} onClick={onScan} />
      </div>
      {showList && (
        <ul
          id={listId}
          role="listbox"
          aria-label={t.home.searchLabel}
          className="absolute inset-x-0 top-full z-30 mt-2 max-h-80 overflow-y-auto rounded-2xl border border-edge bg-white py-1 shadow-float"
        >
          {suggestions.length === 0 ? (
            <li className="px-4 py-3 text-sm text-slate">{t.home.noMatch}</li>
          ) : (
            suggestions.map((m, i) => (
              <li
                key={m.id}
                id={`${listId}-${i}`}
                role="option"
                aria-selected={i === active}
                className={`flex min-h-11 cursor-pointer items-center gap-3 px-4 py-2 ${i === active ? 'bg-teal-soft' : ''}`}
                onMouseEnter={() => setActive(i)}
                // mousedown (not click) fires before the input's blur closes the list.
                onMouseDown={(e) => {
                  e.preventDefault()
                  choose(m)
                }}
              >
                <Pill size={18} aria-hidden="true" className="shrink-0 text-teal-dark" />
                <span className="flex min-w-0 flex-col items-start">
                  <bdi dir="ltr" className="max-w-full truncate font-semibold">
                    {medicineLabel(m)}
                  </bdi>
                  {m.dci && (
                    <bdi dir="ltr" className="max-w-full truncate text-xs text-slate">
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
