import { Pill, Search, Store, X } from 'lucide-react'
import { useId, useMemo, useState } from 'react'
import { HolderLine } from '../HolderLine'
import { NotInRegistryBadge } from '../../components/ui/NotInRegistryBadge'
import type { FoundMedicine, Pharmacy } from '../../data'
import { MIN_QUERY, useMedicineSearch } from '../../hooks/useMedicineSearch'
import { useI18n } from '../../i18n/context'
import { isQuartier } from '../../lib/quartiers'
import { matchesQuery } from '../../lib/search'

const MAX_EACH = 5

type Option = { key: string; group: 'pharmacy'; pharmacy: Pharmacy } | { key: string; group: 'medicine'; medicine: FoundMedicine }

/** Floating search of the map: pharmacies (go to the pin) and medicines (filter the map). */
export function MapSearch({
  pharmacies,
  onPharmacy,
  onMedicine,
}: {
  pharmacies: Pharmacy[]
  onPharmacy: (id: string) => void
  onMedicine: (id: string) => void
}) {
  const { t } = useI18n()
  const id = useId()
  const [query, setQuery] = useState('')
  const [open, setOpen] = useState(false)
  const [active, setActive] = useState(0)

  const { found, state } = useMedicineSearch(query, MAX_EACH)
  const options: Option[] = useMemo(() => {
    if (!query.trim()) return []
    const quartier = (p: Pharmacy) => (isQuartier(p.quartier) ? t.quartiers[p.quartier] : null)
    return [
      ...pharmacies
        .filter((p) => matchesQuery(query, [p.name, quartier(p)]))
        .slice(0, MAX_EACH)
        .map((pharmacy): Option => ({ key: `p-${pharmacy.id}`, group: 'pharmacy', pharmacy })),
      ...(query.trim().length < MIN_QUERY ? [] : found).map((medicine): Option => ({ key: `m-${medicine.id}`, group: 'medicine', medicine })),
    ]
  }, [query, pharmacies, found, t])
  const showList = open && query.trim() !== ''

  const choose = (o: Option) => {
    setOpen(false)
    setQuery('')
    if (o.group === 'pharmacy') onPharmacy(o.pharmacy.id)
    else onMedicine(o.medicine.id)
  }

  return (
    <div className="relative min-w-0 flex-1">
      <div className="flex h-12.5 items-center gap-2.5 rounded-2xl bg-(--map-panel) ps-3.5 pe-1 text-(--map-ink) shadow-[0_8px_20px_rgba(6,24,47,.18)] focus-within:outline-2 focus-within:outline-teal">
        <Search size={18} strokeWidth={2.4} className="shrink-0 text-teal" aria-hidden="true" />
        <input
          type="search"
          role="combobox"
          aria-label={t.map.searchLabel}
          aria-expanded={showList}
          aria-controls={id}
          aria-autocomplete="list"
          aria-activedescendant={showList && options[active] ? `${id}-${active}` : undefined}
          autoComplete="off"
          enterKeyHint="search"
          placeholder={t.map.searchPlaceholder}
          className="h-full min-w-0 flex-1 bg-transparent text-[15px] outline-none placeholder:text-(--map-muted) [&::-webkit-search-cancel-button]:hidden"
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
              setActive((i) => Math.min(i + 1, options.length - 1))
            } else if (e.key === 'ArrowUp') {
              e.preventDefault()
              setActive((i) => Math.max(i - 1, 0))
            } else if (e.key === 'Enter' && options[active]) {
              e.preventDefault()
              choose(options[active])
            } else if (e.key === 'Escape') setOpen(false)
          }}
        />
        {query && (
          <button
            type="button"
            aria-label={t.ui.close}
            onClick={() => setQuery('')}
            className="flex size-11 shrink-0 items-center justify-center rounded-control focus-visible:outline-2 focus-visible:outline-teal"
          >
            <X size={18} aria-hidden="true" />
          </button>
        )}
      </div>
      {showList && (
        <ul
          id={id}
          role="listbox"
          aria-label={t.map.searchLabel}
          className="absolute inset-x-0 top-full mt-2 max-h-[50dvh] overflow-y-auto rounded-2xl bg-(--map-panel) py-1 text-(--map-ink) shadow-float"
        >
          {options.length === 0 && (
            <li role="status" className="px-4 py-3 text-sm text-(--map-muted)">
              {state === 'loading' ? t.home.searching : state === 'error' ? t.home.searchError : t.map.noMatch}
            </li>
          )}
          {options.map((o, i) => {
            const Icon = o.group === 'pharmacy' ? Store : Pill
            const second = o.group === 'pharmacy' ? (isQuartier(o.pharmacy.quartier) ? t.quartiers[o.pharmacy.quartier] : t.map.pharmacies) : (o.medicine.form ?? t.map.medicines)
            return (
              <li
                key={o.key}
                id={`${id}-${i}`}
                role="option"
                aria-selected={i === active}
                className={`flex min-h-12 cursor-pointer items-center gap-3 px-4 py-2 ${i === active ? 'bg-(--map-soft)' : ''}`}
                onMouseEnter={() => setActive(i)}
                // mousedown (not click) fires before the input's blur closes the list.
                onMouseDown={(e) => {
                  e.preventDefault()
                  choose(o)
                }}
              >
                <Icon size={18} aria-hidden="true" className="shrink-0 text-teal" />
                <span className="flex min-w-0 flex-col items-start">
                  <bdi className="max-w-full truncate text-[15px] font-semibold">{o.group === 'pharmacy' ? o.pharmacy.name : o.medicine.name}</bdi>
                  <bdi className="max-w-full truncate text-xs text-(--map-muted)">{second}</bdi>
                  {o.group === 'medicine' && o.medicine.namesake && o.medicine.holder && <HolderLine holder={o.medicine.holder} className="text-(--map-ink)" />}
                  {o.group === 'medicine' && o.medicine.source === 'pharmacy' && <NotInRegistryBadge className="mt-0.5" />}
                </span>
              </li>
            )
          })}
        </ul>
      )}
    </div>
  )
}
