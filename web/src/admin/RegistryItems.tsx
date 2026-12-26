import { ArrowLeft, ArrowRight, Link2, TriangleAlert } from 'lucide-react'
import type { ReactNode } from 'react'
import { Price } from '../components/Numbers'
import { Plural } from '../components/Template'
import { Tag } from '../components/ui/Chip'
import type { RegistryLine, RegistryMedicine } from '../data'
import { useI18n } from '../i18n/context'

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
}: {
  line: RegistryLine
  /** Repeated line with the same data: nothing to decide. */
  exactCopy: boolean
}) {
  const { t } = useI18n()
  const tr = t.admin.registry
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
    </Row>
  )
}

export function MedicineItem({ medicine }: { medicine: RegistryMedicine }) {
  const { t } = useI18n()
  const tr = t.admin.registry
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
    </Row>
  )
}
