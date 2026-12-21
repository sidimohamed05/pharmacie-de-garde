import { Minus, TrendingDown, TrendingUp } from 'lucide-react'
import { Num } from '../../components/Numbers'
import { Template } from '../../components/Template'
import { useI18n } from '../../i18n/context'

/**
 * Change against the previous period: arrow + word + percent (never the color alone).
 * Nothing to compare (previous = 0): a plain sentence.
 */
export function Delta({ now, before, against, tone = 'light' }: { now: number; before: number; against: string; tone?: 'light' | 'dark' }) {
  const { t } = useI18n()
  const ts = t.stats
  const muted = tone === 'dark' ? 'text-on-navy-muted' : 'text-slate'
  if (before <= 0) {
    return <span className={`text-xs ${muted}`}>{now > 0 ? ts.deltaNew.replace('{against}', against) : ts.deltaNone.replace('{against}', against)}</span>
  }
  const ratio = (now - before) / before
  const same = Math.abs(ratio) < 0.005
  const up = ratio > 0
  const Icon = same ? Minus : up ? TrendingUp : TrendingDown
  const color = same ? muted : tone === 'dark' ? (up ? 'text-lime' : 'text-white') : up ? 'text-teal-dark' : 'text-danger'
  return (
    <span className={`inline-flex items-center gap-1 text-xs font-semibold ${color}`}>
      <Icon size={14} strokeWidth={2.4} aria-hidden="true" />
      {same ? (
        ts.deltaSame.replace('{against}', against)
      ) : (
        <Template
          text={up ? ts.deltaUp : ts.deltaDown}
          values={{ pct: <Num value={Math.abs(ratio)} options={{ style: 'percent', maximumFractionDigits: 0 }} />, against }}
        />
      )}
    </span>
  )
}
