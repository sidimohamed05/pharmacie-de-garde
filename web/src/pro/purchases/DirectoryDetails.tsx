import { Globe, Mail, MapPin, MessageCircle, RotateCcw } from 'lucide-react'
import { Num, Phone } from '../../components/Numbers'
import { Plural } from '../../components/Template'
import type { Supplier } from '../../data'
import { useI18n } from '../../i18n/context'
import { whatsappUrl } from '../../lib/links'

const link = 'inline-flex min-h-9 items-center gap-1 text-sm font-semibold text-teal-dark underline'

/** A delay in hours, said in days when it is whole days. */
export function Delay({ hours }: { hours: number }) {
  const { t } = useI18n()
  return hours % 24 === 0 ? (
    <Plural n={hours / 24} forms={t.purchases.days} />
  ) : (
    <>
      <Num value={hours} /> {t.directory.hours}
    </>
  )
}

/** What the directory knows of this supplier; the pharmacy's own phones and address come first. */
export function DirectoryDetails({ supplier }: { supplier: Supplier }) {
  const { t } = useI18n()
  const td = t.directory
  const d = supplier.directory
  const own = supplier.return_hours
  if (!d && !own) return null
  const phones = !supplier.phone && !supplier.other_phones.length ? (d?.phones ?? []) : []
  const whatsapp = d?.whatsapp?.replace(/\D/g, '') ?? ''
  return (
    <div className="flex flex-col gap-0.5">
      {d && <p className="text-xs font-bold text-teal-dark">{td.kinds[d.kind]}</p>}
      {phones.length > 0 && (
        <p className="flex flex-wrap gap-x-3">
          {phones.map((phone) => (
            <a key={phone} href={`tel:${phone.replace(/\s/g, '')}`} className="text-sm text-teal-dark underline">
              <Phone value={phone} />
            </a>
          ))}
        </p>
      )}
      {d && !supplier.address && d.address && (
        <p className="flex items-start gap-1 text-sm break-words text-slate">
          <MapPin size={14} aria-hidden="true" className="mt-0.5 shrink-0" />
          <bdi>{d.address}</bdi>
        </p>
      )}
      {d && (whatsapp || d.email || d.website) && (
        <p className="flex flex-wrap gap-x-3">
          {whatsapp && (
            <a href={whatsappUrl(whatsapp.length === 8 ? `222${whatsapp}` : whatsapp, '')} target="_blank" rel="noreferrer" className={link}>
              <MessageCircle size={14} aria-hidden="true" />
              {td.whatsapp}
            </a>
          )}
          {d.email && (
            <a href={`mailto:${d.email}`} className={link}>
              <Mail size={14} aria-hidden="true" />
              <bdi dir="ltr">{d.email}</bdi>
            </a>
          )}
          {d.website && (
            <a href={/^https?:\/\//i.test(d.website) ? d.website : `https://${d.website}`} target="_blank" rel="noreferrer" className={link}>
              <Globe size={14} aria-hidden="true" />
              {td.website}
            </a>
          )}
        </p>
      )}
      {(own || d?.return_hours_nktt || d?.return_hours_interior) && (
        <p className="flex flex-wrap items-center gap-x-2 text-sm text-slate">
          <RotateCcw size={14} aria-hidden="true" />
          <span>{td.returnDelay}:</span>
          {own ? (
            <Delay hours={own} />
          ) : (
            <>
              {d?.return_hours_nktt && (
                <span>
                  {td.nktt} <Delay hours={d.return_hours_nktt} />
                </span>
              )}
              {d?.return_hours_interior && (
                <span>
                  {td.interior} <Delay hours={d.return_hours_interior} />
                </span>
              )}
            </>
          )}
        </p>
      )}
    </div>
  )
}
