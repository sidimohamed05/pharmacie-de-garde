import { Ban, LoaderCircle, PackageX, Undo2 } from 'lucide-react'
import { useEffect, useState } from 'react'
import { useLocation, useParams } from 'react-router'
import { Alert, Button, TextField } from '../../components/Form'
import { Num } from '../../components/Numbers'
import { Chip, ChipRow } from '../../components/ui/Chip'
import { getPharmacyItems, setPharmacyExclusion, type PharmacyItem } from '../../data'
import { useI18n } from '../../i18n/context'
import { proErrorMessage } from '../../pro/errors'
import { ProPage } from '../../pro/ProPage'

const PAGE = 30

/**
 * Supervisor (047): the items of one pharmacy. « Exclude » hides an item from citizens in THIS pharmacy only: the pharmacy keeps
 * the stock and keeps selling it, the other pharmacies are untouched. The supervisor sees the level a citizen would see, never a quantity.
 */
export default function PharmacyItemsPage() {
  const { t } = useI18n()
  const tu = t.unreg
  const { id } = useParams()
  const state = useLocation().state as { name?: string } | null
  const [search, setSearch] = useState('')
  const [onlyExcluded, setOnlyExcluded] = useState(false)
  const [items, setItems] = useState<PharmacyItem[] | null>(null)
  const [total, setTotal] = useState(0)
  const [offset, setOffset] = useState(0)
  const [reload, setReload] = useState(0)
  const [busyId, setBusyId] = useState<string | null>(null)
  const [error, setError] = useState<string | null>(null)

  useEffect(() => setOffset(0), [search, onlyExcluded])
  useEffect(() => {
    if (!id) return
    let active = true
    const timer = window.setTimeout(() => {
      getPharmacyItems(id, search, onlyExcluded, 0, offset + PAGE)
        .then((list) => {
          if (!active) return
          setItems(list.items)
          setTotal(list.total)
          setError(null)
        })
        .catch((e) => active && setError(proErrorMessage(e, t)))
    }, 250)
    return () => {
      active = false
      window.clearTimeout(timer)
    }
  }, [id, search, onlyExcluded, offset, reload, t])

  if (!id) return null

  async function toggle(item: PharmacyItem) {
    setBusyId(item.medicine_id)
    setError(null)
    try {
      await setPharmacyExclusion(id as string, item.medicine_id, !item.excluded_here)
      setReload((n) => n + 1)
    } catch (e) {
      setError(proErrorMessage(e, t))
    } finally {
      setBusyId(null)
    }
  }

  const levelText = { available: tu.levelAvailable, low: tu.levelLow, out: tu.levelOut }

  return (
    <ProPage title={tu.itemsTitle} subtitle={<bdi>{state?.name ?? id}</bdi>} icon={PackageX} back="/admin/pharmacies">
      <p className="text-sm text-slate">{tu.itemsText}</p>
      <ChipRow label={tu.itemsTitle}>
        <Chip selected={!onlyExcluded} onClick={() => setOnlyExcluded(false)}>
          {tu.all}
        </Chip>
        <Chip selected={onlyExcluded} onClick={() => setOnlyExcluded(true)}>
          {tu.itemsOnlyExcluded}
        </Chip>
      </ChipRow>
      <TextField label={tu.itemsSearch} value={search} onChange={(e) => setSearch(e.target.value)} dir="auto" />
      {error && <Alert kind="error">{error}</Alert>}
      {!items ? (
        !error && (
          <p role="status" className="inline-flex items-center gap-2 text-slate">
            <LoaderCircle size={18} aria-hidden="true" className="motion-safe:animate-spin" />
            {t.common.loading}
          </p>
        )
      ) : items.length === 0 ? (
        <p className="rounded-card bg-white p-4 text-slate">{tu.none}</p>
      ) : (
        <>
          <ul className="grid gap-3 lg:grid-cols-2">
            {items.map((m) => (
              <li key={m.medicine_id} className="flex flex-col gap-2 rounded-card bg-white p-4">
                <bdi className="font-bold">{[m.name, m.form].filter(Boolean).join(' · ')}</bdi>
                <span className="flex flex-wrap items-center gap-x-3 text-xs text-slate">
                  <span>{m.registry ? tu.itemRegistry : tu.itemPrivate}</span>
                  <span>{levelText[m.level]}</span>
                  {m.excluded_here && <span className="font-semibold text-warn-ink">{tu.itemExcludedHere}</span>}
                  {m.hidden_everywhere && <span className="font-semibold">{tu.itemExcludedAll}</span>}
                </span>
                <div>
                  <Button
                    type="button"
                    variant="secondary"
                    loading={busyId === m.medicine_id}
                    disabled={busyId !== null}
                    onClick={() => void toggle(m)}
                  >
                    {m.excluded_here ? (
                      <>
                        <Undo2 size={18} aria-hidden="true" /> {tu.itemInclude}
                      </>
                    ) : (
                      <>
                        <Ban size={18} aria-hidden="true" /> {tu.itemExclude}
                      </>
                    )}
                  </Button>
                </div>
              </li>
            ))}
          </ul>
          {items.length < total && (
            <div>
              <Button type="button" variant="secondary" onClick={() => setOffset((n) => n + PAGE)}>
                {tu.more} (<Num value={total - items.length} />)
              </Button>
            </div>
          )}
        </>
      )}
    </ProPage>
  )
}
