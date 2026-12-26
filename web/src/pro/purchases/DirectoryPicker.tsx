import { Check, LoaderCircle, Plus, Search } from 'lucide-react'
import { useEffect, useState } from 'react'
import { Alert } from '../../components/Form'
import { Phone } from '../../components/Numbers'
import { Chip, ChipRow } from '../../components/ui/Chip'
import { getSupplierDirectory, saveSupplier, SUPPLIER_KINDS, type PharmacyDirectoryEntry, type SupplierKind } from '../../data'
import { useI18n } from '../../i18n/context'
import { fold } from '../../lib/search'
import { proErrorMessage } from '../errors'

/** The shared directory: one tap adds a distributor, its details come with it. */
export function DirectoryPicker({ pharmacyId, onAdded }: { pharmacyId: string; onAdded: (supplierId: string) => void | Promise<void> }) {
  const { t } = useI18n()
  const td = t.directory
  const [entries, setEntries] = useState<PharmacyDirectoryEntry[] | null>(null)
  const [query, setQuery] = useState('')
  const [kind, setKind] = useState<SupplierKind | null>(null)
  const [adding, setAdding] = useState<string | null>(null)
  const [error, setError] = useState<string | null>(null)

  useEffect(() => {
    let active = true
    getSupplierDirectory(pharmacyId)
      .then((list) => active && setEntries(list))
      .catch((e) => active && setError(proErrorMessage(e, t)))
    return () => {
      active = false
    }
  }, [pharmacyId, t])

  const add = async (entry: PharmacyDirectoryEntry) => {
    setAdding(entry.id)
    setError(null)
    try {
      // Only the name: the server links it to the entry, whose details are shown from there.
      const id = await saveSupplier(pharmacyId, null, {
        name: entry.name,
        phone: '',
        address: '',
        bankAccount: '',
        note: '',
        customerNo: '',
        repName: '',
        otherPhones: [],
        terms: 'cash',
        creditDays: null,
      })
      await onAdded(id)
    } catch (e) {
      setError(proErrorMessage(e, t))
      setAdding(null)
    }
  }

  const needle = fold(query.trim())
  const shown = (entries ?? []).filter(
    (d) => (!kind || d.kind === kind) && (!needle || fold([d.name, ...d.aliases, d.activity].join(' ')).includes(needle)),
  )

  return (
    <div className="fields-clear flex flex-col gap-3">
      <div className="relative">
        <Search size={20} aria-hidden="true" className="pointer-events-none absolute inset-y-0 start-3 my-auto text-teal-dark" />
        <input
          type="search"
          value={query}
          onChange={(e) => setQuery(e.target.value)}
          placeholder={t.purchases.searchSupplier}
          aria-label={t.purchases.searchSupplier}
          className="h-12 w-full rounded-control border-2 border-teal bg-white ps-10 pe-3 text-navy placeholder:text-slate"
        />
      </div>
      <ChipRow label={td.kind}>
        <Chip selected={kind === null} onClick={() => setKind(null)}>
          {td.allKinds}
        </Chip>
        {SUPPLIER_KINDS.map((k) => (
          <Chip key={k} selected={kind === k} onClick={() => setKind(k)}>
            {td.kinds[k]}
          </Chip>
        ))}
      </ChipRow>
      {error && <Alert kind="error">{error}</Alert>}
      {!entries ? (
        !error && (
          <p role="status" className="inline-flex items-center gap-2 text-slate">
            <LoaderCircle size={18} aria-hidden="true" className="motion-safe:animate-spin" />
            {t.common.loading}
          </p>
        )
      ) : shown.length === 0 ? (
        <p className="rounded-card border border-dashed border-edge p-3 text-sm text-slate">{td.notFound}</p>
      ) : (
        <ul className="flex max-h-96 flex-col gap-2 overflow-y-auto">
          {shown.map((d) => (
            <li key={d.id} className="flex items-center justify-between gap-3 rounded-card border border-edge bg-white p-3">
              <span className="min-w-0 text-sm">
                <bdi className="block font-bold break-words">{d.name}</bdi>
                <span className="block text-slate">{td.kinds[d.kind]}</span>
                {d.phones[0] && <Phone value={d.phones[0]} />}
              </span>
              {d.supplier_id ? (
                <span className="inline-flex shrink-0 items-center gap-1 text-sm font-bold text-teal-dark">
                  <Check size={16} aria-hidden="true" />
                  {td.added}
                </span>
              ) : (
                <button
                  type="button"
                  disabled={adding !== null}
                  onClick={() => void add(d)}
                  className="inline-flex min-h-11 shrink-0 items-center gap-1.5 rounded-control bg-navy px-3 text-sm font-bold text-white disabled:opacity-50"
                >
                  {adding === d.id ? <LoaderCircle size={16} aria-hidden="true" className="motion-safe:animate-spin" /> : <Plus size={16} aria-hidden="true" />}
                  {td.add}
                </button>
              )}
            </li>
          ))}
        </ul>
      )}
    </div>
  )
}
