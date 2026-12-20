import { ArrowLeft, ArrowRight, Check, Link2, Link2Off, TriangleAlert, Undo2, X } from 'lucide-react'
import type { ReactNode } from 'react'
import { Button } from '../components/Form'
import { Num, Price } from '../components/Numbers'
import { Plural, Template } from '../components/Template'
import { Tag } from '../components/ui/Chip'
import type { RegistryLine, RegistryMedicine } from '../data'
import { useI18n } from '../i18n/context'

const small = 'h-11 px-3 text-sm'

function Label({ name, form, dci, extra }: { name: string; form: string | null; dci: string | null; extra?: string | null }) {
  const second = [dci, extra].filter(Boolean).join(' · ')
  return (
    <div className="min-w-0 flex-1 basis-64">
      <p className="break-words">
        <bdi dir="ltr">
          <span className="font-bold">{name}</span>
          {form && <span> · {form}</span>}
        </bdi>
      </p>
      {second && (
        <p className="text-sm break-words text-slate">
          <bdi dir="ltr">{second}</bdi>
        </p>
      )}
    </div>
  )
}

/** "50 → 55 MRU": the old price first, in the reading direction. */
function PriceCell({ line }: { line: RegistryLine }) {
  const { t, dir } = useI18n()
  const Arrow = dir === 'rtl' ? ArrowLeft : ArrowRight
  if (line.price === null) return <span className="text-sm text-slate">{t.admin.registry.noPrice}</span>
  const changed = line.previous_price !== null && line.previous_price !== line.price
  return (
    <p className="inline-flex flex-wrap items-center gap-1.5 font-semibold">
      {changed && line.previous_price !== null && (
        <>
          <span className="font-normal text-slate">
            <span className="sr-only">{t.admin.registry.oldPrice} </span>
            <Price value={line.previous_price} />
          </span>
          <Arrow size={14} aria-hidden="true" className="text-slate" />
        </>
      )}
      <Price value={line.price} />
    </p>
  )
}

function Row({ children }: { children: ReactNode }) {
  return <li className="flex flex-col gap-3 p-4">{children}</li>
}

export function LineItem({
  line,
  exactCopy,
  busy,
  onDecide,
}: {
  line: RegistryLine
  /** Repeated line with the same data: nothing to decide. */
  exactCopy: boolean
  busy: boolean
  onDecide: (decision: 'accept' | 'skip' | null) => void
}) {
  const { t } = useI18n()
  const tr = t.admin.registry
  const decided = line.decision !== null && !line.applied
  return (
    <Row>
      <div className="flex flex-wrap items-start justify-between gap-x-6 gap-y-2">
        <Label name={line.name} form={line.form} dci={line.dci} extra={line.holder} />
        <PriceCell line={line} />
      </div>
      <div className="flex flex-wrap items-center gap-2 text-sm text-slate empty:hidden">
        {line.source && <Tag>{/hors/i.test(line.source) ? tr.notMonopoly : tr.monopoly}</Tag>}
        {line.medicine && (line.medicine.name !== line.name || line.medicine.form !== line.form) && (
          <span className="inline-flex flex-wrap items-center gap-1">
            <Link2 size={15} aria-hidden="true" className="shrink-0" />
            {tr.inCatalogAs}
            <bdi dir="ltr" className="text-navy">
              {line.medicine.name}
              {line.medicine.form && ` · ${line.medicine.form}`}
            </bdi>
          </span>
        )}
      </div>
      {line.reason && !exactCopy && (
        <p className="flex items-start gap-2 rounded-control bg-warn-soft px-3 py-2 text-sm">
          <TriangleAlert size={16} aria-hidden="true" className="mt-0.5 shrink-0 text-warn-ink" />
          <span>
            {tr.reasons[line.reason]}
            {line.to_check && line.reason === 'to_check' && (
              <bdi dir="ltr" className="block text-slate">
                {line.to_check}
              </bdi>
            )}
          </span>
        </p>
      )}
      {line.reason && !exactCopy && !line.applied && (
        <div className="flex flex-wrap gap-2">
          <Button type="button" className={small} disabled={busy} onClick={() => onDecide('accept')}>
            <Check size={16} aria-hidden="true" />
            {line.reason === 'duplicate' ? tr.acceptThis : tr.accept}
          </Button>
          <Button type="button" variant="secondary" className={small} disabled={busy} onClick={() => onDecide('skip')}>
            <X size={16} aria-hidden="true" />
            {tr.skip}
          </Button>
        </div>
      )}
      {!line.reason && decided && (
        <div className="flex flex-wrap items-center gap-3 text-sm">
          <span className="inline-flex items-center gap-1.5 font-semibold">
            {line.decision === 'accept' ? <Check size={16} aria-hidden="true" /> : <X size={16} aria-hidden="true" />}
            {line.decision === 'accept' ? tr.accepted : tr.skipped}
          </span>
          <Button type="button" variant="secondary" className={small} disabled={busy} onClick={() => onDecide(null)}>
            <Undo2 size={16} aria-hidden="true" />
            {tr.undo}
          </Button>
        </div>
      )}
    </Row>
  )
}

export function MedicineItem({
  medicine,
  closed,
  busy,
  onDecide,
}: {
  medicine: RegistryMedicine
  /** Edition already applied: too late to link. */
  closed: boolean
  busy: boolean
  onDecide: (decision: number | 'separate' | null) => void
}) {
  const { t } = useI18n()
  const tr = t.admin.registry
  const linked = medicine.suggestions.find((s) => s.n === medicine.line_n)
  return (
    <Row>
      <div className="flex flex-wrap items-start justify-between gap-x-6 gap-y-2">
        <Label name={medicine.name} form={medicine.form} dci={medicine.dci} extra={medicine.holder} />
        <div className="flex flex-wrap items-center gap-2">
          {medicine.price !== null && (
            <span className="font-semibold">
              <Price value={medicine.price} />
            </span>
          )}
          <Tag>{medicine.pharmacies > 0 ? <span><Plural n={medicine.pharmacies} forms={tr.inPharmacies} /></span> : tr.inNoPharmacy}</Tag>
          {!medicine.verified && <Tag>{tr.unverified}</Tag>}
        </div>
      </div>
      {medicine.decision ? (
        <div className="flex flex-wrap items-center gap-3 text-sm">
          <span className="inline-flex flex-wrap items-center gap-1.5 font-semibold">
            {medicine.decision === 'link' ? <Link2 size={16} aria-hidden="true" /> : <Link2Off size={16} aria-hidden="true" />}
            {medicine.decision === 'link' ? (
              <span>
                <Template
                  text={tr.linkedTo}
                  values={{ name: <bdi dir="ltr">{linked ? [linked.name, linked.form].filter(Boolean).join(' · ') : <Num value={medicine.line_n ?? 0} />}</bdi> }}
                />
              </span>
            ) : (
              tr.separated
            )}
          </span>
          {!closed && (
            <Button type="button" variant="secondary" className={small} disabled={busy} onClick={() => onDecide(null)}>
              <Undo2 size={16} aria-hidden="true" />
              {tr.undo}
            </Button>
          )}
        </div>
      ) : (
        !closed &&
        medicine.suggestions.length > 0 && (
          <div className="flex flex-col gap-2">
            <p className="text-sm font-medium">{tr.sameAs}</p>
            <ul className="flex flex-col gap-2">
              {medicine.suggestions.map((s) => (
                <li key={s.n}>
                  <button
                    type="button"
                    disabled={busy}
                    onClick={() => onDecide(s.n)}
                    className="flex min-h-11 w-full flex-wrap items-center gap-x-3 gap-y-1 rounded-control border border-edge bg-white px-3 py-2 text-start hover:border-teal hover:bg-teal-soft disabled:opacity-60"
                  >
                    <Link2 size={16} aria-hidden="true" className="shrink-0 text-teal-dark" />
                    <bdi dir="ltr" className="min-w-0 flex-1 break-words">
                      <span className="font-semibold">{s.name}</span>
                      {s.form && ` · ${s.form}`}
                      {(s.dci || s.holder) && <span className="block text-sm text-slate">{[s.dci, s.holder].filter(Boolean).join(' · ')}</span>}
                    </bdi>
                    {s.price !== null && (
                      <span className="text-sm">
                        <Price value={s.price} />
                      </span>
                    )}
                  </button>
                </li>
              ))}
            </ul>
            <Button type="button" variant="secondary" className={`${small} self-start`} disabled={busy} onClick={() => onDecide('separate')}>
              <Link2Off size={16} aria-hidden="true" />
              {tr.separate}
            </Button>
          </div>
        )
      )}
    </Row>
  )
}
