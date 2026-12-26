import { BadgeCheck, BookOpen, CircleHelp, LoaderCircle, Pill, ThumbsDown, ThumbsUp } from 'lucide-react'
import { useEffect, useMemo, useState } from 'react'
import { Alert, Button, Form, TextField } from '../components/Form'
import { Ltr } from '../components/Numbers'
import { Template } from '../components/Template'
import {
  addBarcodeProduct,
  getPharmacyCatalog,
  setBarcodeLink,
  type BarcodeMedicine,
  type DisputedBarcode,
  type ReferenceBarcode,
  type SuggestedBarcode,
  type UnknownBarcode,
  type CatalogMedicine,
} from '../data'
import { useI18n } from '../i18n/context'
import { MedicineSuggestBox } from './MedicineSuggestBox'
import { proErrorMessage } from './errors'

type Unresolved = SuggestedBarcode | DisputedBarcode | ReferenceBarcode | UnknownBarcode

const label = (m: { name: string; form: string | null; dci: string | null }) => [m.name, m.form].filter(Boolean).join(' · ')

function MedicineLine({ m }: { m: BarcodeMedicine }) {
  return (
    <span className="flex min-w-0 flex-col">
      <bdi className="font-bold">{label(m)}</bdi>
      {m.dci && <bdi className="text-sm text-slate">{m.dci}</bdi>}
    </span>
  )
}

/**
 * A scanned code the dictionary cannot open by itself (045):
 *  - suggested by another pharmacy → « yes, this is it » / « no, another medicine »;
 *  - named by the BDPM or Open Beauty Facts (058) → one confirmation adds the product and teaches the code;
 *  - unknown or disputed → « what is this medicine? » with the predictive search of the national registry; an
 *    unknown product that is not there is typed once, by name.
 * The choice is saved for every pharmacy (set_barcode_link) and `onResolved` gets the medicine.
 * Everyone who can sell may answer (owner, co-owner, worker): the server refuses anyone else.
 */
export function BarcodeResolve({
  pharmacyId,
  resolution,
  onResolved,
}: {
  pharmacyId: string
  resolution: Unresolved
  onResolved: (medicine: BarcodeMedicine) => void
}) {
  const { t } = useI18n()
  const tb = t.barcodes
  const [picking, setPicking] = useState(resolution.state !== 'suggested' && resolution.state !== 'reference')
  const [typedName, setTypedName] = useState('')
  const [chosen, setChosen] = useState<BarcodeMedicine | null>(null)
  const [catalog, setCatalog] = useState<CatalogMedicine[] | null>(null)
  const [query, setQuery] = useState('')
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<string | null>(null)
  const stockIds = useMemo(() => new Set<string>(), [])

  useEffect(() => {
    if (!picking || catalog) return
    let active = true
    getPharmacyCatalog(pharmacyId)
      .catch(() => [] as CatalogMedicine[]) // logged by the data layer
      .then((list) => active && setCatalog(list))
    return () => {
      active = false
    }
  }, [picking, catalog, pharmacyId])

  const save = async (m: BarcodeMedicine) => {
    setBusy(true)
    setError(null)
    try {
      await setBarcodeLink(pharmacyId, resolution.code, m.id)
      setBusy(false)
      onResolved(m)
    } catch (e) {
      setBusy(false)
      setError(proErrorMessage(e, t))
    }
  }

  // A new product of this pharmacy: the outside name (null), or the one typed here.
  const add = async (name: string | null) => {
    setBusy(true)
    setError(null)
    try {
      const medicine = await addBarcodeProduct(pharmacyId, resolution.code, name)
      setBusy(false)
      onResolved(medicine)
    } catch (e) {
      setBusy(false)
      setError(proErrorMessage(e, t))
    }
  }

  if (resolution.state === 'reference' && !picking) {
    return (
      <div className="flex flex-col gap-3">
        <p className="inline-flex items-center gap-2 font-semibold">
          <BookOpen size={18} aria-hidden="true" className="text-teal-dark" />
          {tb.referenceTitle}
        </p>
        <div className="flex items-start gap-3 rounded-card border border-edge bg-white p-3">
          <Pill size={22} aria-hidden="true" className="mt-0.5 shrink-0 text-teal-dark" />
          <span className="flex min-w-0 flex-col">
            <bdi className="font-bold break-words">{resolution.name}</bdi>
            {[resolution.brand, resolution.form, resolution.dci].filter(Boolean).map((line) => (
              <bdi key={line} className="text-sm break-words text-slate">
                {line}
              </bdi>
            ))}
          </span>
        </div>
        <p className="text-sm text-slate">
          {tb.source}: <bdi className="font-semibold">{resolution.source === 'bdpm' ? tb.sourceBdpm : 'Open Beauty Facts'}</bdi> ·{' '}
          <Ltr>{resolution.code}</Ltr>
        </p>
        {error && <Alert kind="error">{error}</Alert>}
        <div className="flex flex-wrap gap-2">
          <Button type="button" loading={busy} loadingLabel={tb.saving} onClick={() => void add(null)}>
            <BadgeCheck size={18} aria-hidden="true" />
            {tb.addProduct}
          </Button>
          <Button type="button" variant="secondary" disabled={busy} onClick={() => setPicking(true)}>
            <ThumbsDown size={18} aria-hidden="true" />
            {tb.no}
          </Button>
        </div>
      </div>
    )
  }

  if (resolution.state === 'suggested' && !picking) {
    const m = resolution.medicine
    return (
      <div className="flex flex-col gap-3">
        <p className="inline-flex items-center gap-2 font-semibold">
          <CircleHelp size={18} aria-hidden="true" className="text-warn-ink" />
          {tb.suggestedTitle}
        </p>
        <div className="flex items-center gap-3 rounded-card border border-edge bg-white p-3">
          <Pill size={22} aria-hidden="true" className="shrink-0 text-teal-dark" />
          <MedicineLine m={m} />
        </div>
        <p className="text-sm text-slate">
          {tb.pinned.replace('{count}', String(resolution.pharmacies))} · <Ltr>{resolution.code}</Ltr>
        </p>
        <p className="font-semibold">{tb.suggestedAsk}</p>
        {error && <Alert kind="error">{error}</Alert>}
        <div className="flex flex-wrap gap-2">
          <Button type="button" loading={busy} loadingLabel={tb.saving} onClick={() => void save(m)}>
            <ThumbsUp size={18} aria-hidden="true" />
            {tb.yes}
          </Button>
          <Button type="button" variant="secondary" disabled={busy} onClick={() => setPicking(true)}>
            <ThumbsDown size={18} aria-hidden="true" />
            {tb.no}
          </Button>
        </div>
      </div>
    )
  }

  if (chosen) {
    return (
      <div className="flex flex-col gap-3">
        <p className="font-semibold">
          <Template text={tb.confirmText} values={{ code: <Ltr>{resolution.code}</Ltr>, name: <bdi>{label(chosen)}</bdi> }} />
        </p>
        {error && <Alert kind="error">{error}</Alert>}
        <div className="flex flex-wrap gap-2">
          <Button type="button" loading={busy} loadingLabel={tb.saving} onClick={() => void save(chosen)}>
            <BadgeCheck size={18} aria-hidden="true" />
            {tb.confirm}
          </Button>
          <Button type="button" variant="secondary" disabled={busy} onClick={() => setChosen(null)}>
            {tb.change}
          </Button>
        </div>
      </div>
    )
  }

  const candidates = resolution.state === 'disputed' ? resolution.candidates : []
  return (
    <div className="flex flex-col gap-3">
      <p className="inline-flex items-center gap-2 font-semibold">
        <CircleHelp size={18} aria-hidden="true" className="text-warn-ink" />
        {tb.whatTitle} <Ltr className="text-sm font-normal text-slate">{resolution.code}</Ltr>
      </p>
      <p className="text-sm text-slate">{resolution.state === 'disputed' ? tb.disputedNote : tb.whatText}</p>
      {candidates.length > 0 && (
        <div className="flex flex-col gap-2">
          <h3 className="text-sm font-semibold text-slate">{tb.candidates}</h3>
          <ul className="flex flex-col gap-2">
            {candidates.map((c) => (
              <li key={c.id}>
                <button
                  type="button"
                  onClick={() => setChosen(c)}
                  className="flex w-full items-center justify-between gap-3 rounded-card border border-edge bg-white p-3 text-start hover:border-teal focus-visible:outline-2 focus-visible:outline-teal"
                >
                  <MedicineLine m={c} />
                  <span className="shrink-0 text-xs text-slate">{tb.pinned.replace('{count}', String(c.pharmacies))}</span>
                </button>
              </li>
            ))}
          </ul>
        </div>
      )}
      {catalog === null ? (
        <p role="status" className="inline-flex items-center gap-2 text-sm text-slate">
          <LoaderCircle size={16} aria-hidden="true" className="motion-safe:animate-spin" />
          {t.common.loading}
        </p>
      ) : (
        <MedicineSuggestBox
          pharmacyId={pharmacyId}
          items={catalog}
          stockIds={stockIds}
          value={query}
          onChange={setQuery}
          onPick={(m) => setChosen({ id: m.id, name: m.name, dci: m.dci, form: m.form, holder: m.holder ?? null })}
          placeholder={tb.search}
          noMatch={tb.noMatch}
        />
      )}
      {(resolution.state === 'unknown' || resolution.state === 'reference') && (
        <Form
          onSubmit={(e) => {
            e.preventDefault()
            if (typedName.trim().length >= 2) void add(typedName.trim())
          }}
          className="flex flex-col gap-2 border-t border-edge pt-3"
        >
          <TextField
            label={tb.typeName}
            hint={tb.typeNameHint}
            dir="auto"
            autoComplete="off"
            maxLength={200}
            value={typedName}
            onChange={(e) => setTypedName(e.target.value)}
          />
          <Button type="submit" variant="secondary" loading={busy} loadingLabel={tb.saving} disabled={typedName.trim().length < 2}>
            <BadgeCheck size={18} aria-hidden="true" />
            {tb.addProduct}
          </Button>
        </Form>
      )}
      {error && <Alert kind="error">{error}</Alert>}
    </div>
  )
}
