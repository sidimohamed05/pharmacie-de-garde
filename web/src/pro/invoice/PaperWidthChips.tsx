import { Ltr } from '../../components/Numbers'
import { Chip, ChipRow } from '../../components/ui/Chip'
import { useI18n } from '../../i18n/context'
import { PAPER_WIDTHS, type PaperWidth } from './paperWidth'

export function PaperWidthChips({ value, onChange }: { value: PaperWidth; onChange: (width: PaperWidth) => void }) {
  const { t } = useI18n()
  return (
    <div className="flex flex-col gap-1">
      <p className="text-sm font-medium">{t.invoice.paper}</p>
      <ChipRow label={t.invoice.paper}>
        {PAPER_WIDTHS.map((w) => (
          <Chip key={w} selected={value === w} onClick={() => onChange(w)}>
            <Ltr>{w === 'a4' ? 'A4' : `${w} mm`}</Ltr>
          </Chip>
        ))}
      </ChipRow>
      <p className="text-xs text-slate">{t.invoice.paperHint}</p>
    </div>
  )
}
